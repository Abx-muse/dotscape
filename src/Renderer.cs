using System.Reflection;

namespace Dotscape;

/// <summary>2パス描画: 景色を低解像度テクスチャへ → ドットにして画面へ。</summary>
sealed unsafe class Renderer : IDisposable
{
    const float SS = 4f; // 1 ドットあたりの景色テクスチャの画素数（一辺）

    const string Vs = "#version 330\nvoid main(){ vec2 p = vec2(float((gl_VertexID<<1)&2), float(gl_VertexID&2)); gl_Position = vec4(p*2.0-1.0, 0.0, 1.0); }\n";
    const string Header = "#version 330\nout vec4 fragColor;\n";

    uint progScene, progDots, vao, fbo;
    readonly Dictionary<string, int> uniCache = new();
    readonly List<(uint tex, int w, int h)> targets = new();

    public static string LoadShader(string name)
    {
        string dir = Environment.GetEnvironmentVariable("DOTSCAPE_SHADERS");
        if (!string.IsNullOrEmpty(dir) && File.Exists(Path.Combine(dir, name)))
            return File.ReadAllText(Path.Combine(dir, name));
        using var st = Assembly.GetExecutingAssembly().GetManifestResourceStream(name)
            ?? throw new Exception("シェーダーが埋め込まれていない: " + name);
        using var rd = new StreamReader(st);
        return rd.ReadToEnd();
    }

    public void Init()
    {
        progScene = GL.Program(Vs, Header + LoadShader("scene.glsl"));
        progDots = GL.Program(Vs, Header + LoadShader("dots.glsl"));
        uint v, f;
        GL.GenVertexArrays(1, &v); vao = v;
        GL.GenFramebuffers(1, &f); fbo = f;
    }

    int U(uint prog, string name)
    {
        string key = prog + ":" + name;
        if (!uniCache.TryGetValue(key, out int loc)) { loc = GL.Uni(prog, name); uniCache[key] = loc; }
        return loc;
    }

    uint Target(int idx, int w, int h)
    {
        while (targets.Count <= idx) targets.Add((0, 0, 0));
        var t = targets[idx];
        if (t.tex != 0 && t.w == w && t.h == h) return t.tex;
        uint tex = t.tex;
        if (tex == 0) { GL.GenTextures(1, &tex); }
        GL.BindTexture(GL.TEXTURE_2D, tex);
        GL.TexImage2D(GL.TEXTURE_2D, 0, (int)GL.RGBA16F, w, h, 0, GL.RGBA, GL.FLOAT, null);
        GL.TexParameteri(GL.TEXTURE_2D, GL.TEXTURE_MIN_FILTER, (int)GL.LINEAR_MIPMAP_LINEAR);
        GL.TexParameteri(GL.TEXTURE_2D, GL.TEXTURE_MAG_FILTER, (int)GL.LINEAR);
        GL.TexParameteri(GL.TEXTURE_2D, GL.TEXTURE_WRAP_S, (int)GL.CLAMP_TO_EDGE);
        GL.TexParameteri(GL.TEXTURE_2D, GL.TEXTURE_WRAP_T, (int)GL.CLAMP_TO_EDGE);
        GL.GenerateMipmap(GL.TEXTURE_2D);
        targets[idx] = (tex, w, h);
        return tex;
    }

    public struct Frame
    {
        public int SceneA, SceneB;
        public float Mix, Time, Pitch, Exposure, Glow;
        public bool Mono;
    }

    /// <summary>ビューポート (vx,vy,vw,vh) に1枚描く。outFbo=0 なら画面。</summary>
    public void Render(int vx, int vy, int vw, int vh, int idx, in Frame fr, uint outFbo)
    {
        if (vw < 8 || vh < 8) return;
        int tw = Math.Max(32, (int)Math.Ceiling(vw / fr.Pitch * SS));
        int th = Math.Max(32, (int)Math.Ceiling(vh / fr.Pitch * SS));
        uint tex = Target(idx, tw, th);

        GL.BindVertexArray(vao);
        GL.BindFramebuffer(GL.FRAMEBUFFER, fbo);
        GL.FramebufferTexture2D(GL.FRAMEBUFFER, GL.COLOR_ATTACHMENT0, GL.TEXTURE_2D, tex, 0);
        GL.Viewport(0, 0, tw, th);
        GL.UseProgram(progScene);
        GL.Uniform2f(U(progScene, "uRes"), tw, th);
        GL.Uniform1f(U(progScene, "uAspect"), vw / (float)vh);
        GL.Uniform1f(U(progScene, "uTime"), fr.Time);
        GL.Uniform1i(U(progScene, "uSceneA"), fr.SceneA);
        GL.Uniform1i(U(progScene, "uSceneB"), fr.SceneB);
        GL.Uniform1f(U(progScene, "uMix"), fr.Mix);
        GL.Uniform1f(U(progScene, "uCell"), fr.Pitch / vh);
        GL.DrawArrays(GL.TRIANGLES, 0, 3);

        GL.BindTexture(GL.TEXTURE_2D, tex);
        GL.GenerateMipmap(GL.TEXTURE_2D);

        GL.BindFramebuffer(GL.FRAMEBUFFER, outFbo);
        GL.Viewport(vx, vy, vw, vh);
        GL.UseProgram(progDots);
        GL.ActiveTexture(GL.TEXTURE0);
        GL.BindTexture(GL.TEXTURE_2D, tex);
        GL.Uniform1i(U(progDots, "uTex"), 0);
        GL.Uniform2f(U(progDots, "uVp"), vw, vh);
        GL.Uniform2f(U(progDots, "uOrigin"), vx, vy);
        GL.Uniform1f(U(progDots, "uPitch"), fr.Pitch);
        GL.Uniform1f(U(progDots, "uLod"), MathF.Log2(SS) - 0.3f);
        GL.Uniform1f(U(progDots, "uExposure"), fr.Exposure);
        GL.Uniform1f(U(progDots, "uGlow"), fr.Glow);
        GL.Uniform1i(U(progDots, "uMono"), fr.Mono ? 1 : 0);
        GL.DrawArrays(GL.TRIANGLES, 0, 3);
    }

    // ---------------- 重ね描き（ウィジェット） ----------------

    const string OverlayFs = "uniform sampler2D uTex; uniform vec2 uOrigin; uniform vec2 uSize;\n" +
        "void main(){ vec2 uv = (gl_FragCoord.xy - uOrigin) / uSize; uv.y = 1.0 - uv.y; fragColor = texture(uTex, uv); }\n";
    uint progOverlay, overlayTex;
    public bool HasOverlay => overlayTex != 0;

    /// <summary>BGRA・乗算済み・上から下の画素を受け取る。</summary>
    public void UploadOverlay(byte[] px, int w, int h)
    {
        if (progOverlay == 0) progOverlay = GL.Program(Vs, Header + OverlayFs);
        uint tex = overlayTex;
        if (tex == 0) GL.GenTextures(1, &tex);
        overlayTex = tex;
        GL.BindTexture(GL.TEXTURE_2D, tex);
        GL.PixelStorei(GL.UNPACK_ALIGNMENT, 4);
        fixed (byte* p = px) GL.TexImage2D(GL.TEXTURE_2D, 0, (int)GL.RGBA8, w, h, 0, GL.BGRA, GL.UNSIGNED_BYTE, p);
        GL.TexParameteri(GL.TEXTURE_2D, GL.TEXTURE_MIN_FILTER, (int)GL.NEAREST);
        GL.TexParameteri(GL.TEXTURE_2D, GL.TEXTURE_MAG_FILTER, (int)GL.NEAREST);
        GL.TexParameteri(GL.TEXTURE_2D, GL.TEXTURE_WRAP_S, (int)GL.CLAMP_TO_EDGE);
        GL.TexParameteri(GL.TEXTURE_2D, GL.TEXTURE_WRAP_T, (int)GL.CLAMP_TO_EDGE);
    }

    /// <summary>画面（既定のフレームバッファ）の (x,y) 左下基準に w×h で重ねる。</summary>
    public void DrawOverlay(int x, int y, int w, int h)
    {
        if (overlayTex == 0) return;
        GL.BindFramebuffer(GL.FRAMEBUFFER, 0);
        GL.BindVertexArray(vao);
        GL.Viewport(x, y, w, h);
        GL.UseProgram(progOverlay);
        GL.ActiveTexture(GL.TEXTURE0);
        GL.BindTexture(GL.TEXTURE_2D, overlayTex);
        GL.Uniform1i(U(progOverlay, "uTex"), 0);
        GL.Uniform2f(U(progOverlay, "uOrigin"), x, y);
        GL.Uniform2f(U(progOverlay, "uSize"), w, h);
        GL.Enable(GL.BLEND);
        GL.BlendFunc(GL.ONE, GL.ONE_MINUS_SRC_ALPHA);
        GL.DrawArrays(GL.TRIANGLES, 0, 3);
        GL.Disable(GL.BLEND);
    }

    public void Dispose()
    {
        if (overlayTex != 0) { uint o = overlayTex; GL.DeleteTextures(1, &o); overlayTex = 0; }
        if (progOverlay != 0) GL.DeleteProgram(progOverlay);
        foreach (var t in targets) { uint x = t.tex; if (x != 0) GL.DeleteTextures(1, &x); }
        targets.Clear();
        uint f = fbo, v = vao;
        if (f != 0) GL.DeleteFramebuffers(1, &f);
        if (v != 0) GL.DeleteVertexArrays(1, &v);
        if (progScene != 0) GL.DeleteProgram(progScene);
        if (progDots != 0) GL.DeleteProgram(progDots);
    }
}
