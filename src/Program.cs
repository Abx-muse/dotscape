using System.Drawing.Imaging;
using System.Globalization;

namespace Dotscape;

static class Program
{
    [STAThread]
    static int Main(string[] args)
    {
        Application.SetHighDpiMode(HighDpiMode.PerMonitorV2);
        try
        {
            if (args.Length > 0 && args[0] == "--snapshot") return Snapshot(args);
            if (args.Length > 0 && args[0] == "--snapshot-plan") return Snapshot(args);
            if (args.Length > 0 && args[0] == "--widget-png") return Widget.SavePng(args);
            if (args.Length > 1 && args[0] == "--make-icon") { AppIcon.WriteIco(args[1]); return 0; }
            if (args.Length > 0 && args[0] == "--embed-test") return EmbedTest.Run();

            using var mutex = new Mutex(true, "Dotscape.SingleInstance.v1", out bool created);
            if (!created) return 0;
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            Application.Run(new TrayApp(args));
            return 0;
        }
        catch (Exception ex)
        {
            Log.Write("起動時の例外: " + ex);
            if (!(args.Length > 0 && args[0].StartsWith("--snapshot")))
                MessageBox.Show(ex.Message, "Dotscape", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }

    /// <summary>
    /// --snapshot シーン 時刻[,時刻...] 幅 高さ 出力の頭 [ドット間隔]
    /// 画面に出さずに描いて PNG にする（見た目の確認用）。
    /// </summary>
    static unsafe int Snapshot(string[] a)
    {
        // --snapshot-plan 計画ファイル 幅 高さ 出力の頭
        //   計画ファイルは1行1コマ：時刻 シーンA シーンB 混ぜ具合 ドット間隔（動画の合成用。名前は通し番号）
        bool plan = a[0] == "--snapshot-plan";
        var frames = new List<Renderer.Frame>();
        int w, h; string outp; bool seq; int scene = 0;
        bool mono = a.Contains("--mono");
        if (plan)
        {
            w = int.Parse(a[2]); h = int.Parse(a[3]); outp = a[4]; seq = true;
            foreach (var line in File.ReadAllLines(a[1]))
            {
                var f = line.Split((char[])null, StringSplitOptions.RemoveEmptyEntries);
                if (f.Length < 5) continue;
                float P(int i) => float.Parse(f[i], CultureInfo.InvariantCulture);
                frames.Add(new Renderer.Frame { Time = P(0), SceneA = int.Parse(f[1]), SceneB = int.Parse(f[2]), Mix = P(3), Pitch = P(4), Exposure = 2.4f, Glow = 0.10f, Mono = mono });
            }
        }
        else
        {
            scene = int.Parse(a[1]);
            float[] times = a[2].Split(',').Select(s => float.Parse(s, CultureInfo.InvariantCulture)).ToArray();
            w = int.Parse(a[3]); h = int.Parse(a[4]);
            outp = a[5];
            float pitch = a.Length > 6 && !a[6].StartsWith("--") ? float.Parse(a[6], CultureInfo.InvariantCulture) : 11f;
            seq = a.Contains("--seq");  // 動画用：時刻ではなく通し番号で名前を付ける
            foreach (float t in times)
                frames.Add(new Renderer.Frame { SceneA = scene, SceneB = scene, Mix = 0, Time = t, Pitch = pitch, Exposure = 2.4f, Glow = 0.10f, Mono = mono });
        }

        IntPtr hwnd = GlWindow.Create(N.WS_POPUP, N.WS_EX_TOOLWINDOW, 0, 0, 64, 64, IntPtr.Zero);
        IntPtr dc = N.GetDC(hwnd);
        IntPtr rc = N.wglCreateContext(dc);
        N.wglMakeCurrent(dc, rc);
        GL.Load();
        Log.Write($"GL: {GL.Str(GL.RENDERER)} / {GL.Str(GL.VERSION)}");
        var r = new Renderer();
        r.Init();

        uint tex, fbo;
        GL.GenTextures(1, &tex);
        GL.BindTexture(GL.TEXTURE_2D, tex);
        GL.TexImage2D(GL.TEXTURE_2D, 0, (int)GL.RGBA8, w, h, 0, GL.RGBA, GL.UNSIGNED_BYTE, null);
        GL.TexParameteri(GL.TEXTURE_2D, GL.TEXTURE_MIN_FILTER, (int)GL.LINEAR);
        GL.GenFramebuffers(1, &fbo);
        GL.BindFramebuffer(GL.FRAMEBUFFER, fbo);
        GL.FramebufferTexture2D(GL.FRAMEBUFFER, GL.COLOR_ATTACHMENT0, GL.TEXTURE_2D, tex, 0);
        if (GL.CheckFramebufferStatus(GL.FRAMEBUFFER) != GL.FRAMEBUFFER_COMPLETE) throw new Exception("FBO 不完全");

        byte[] px = new byte[w * h * 4];
        int idx = 0;
        foreach (var fr in frames)
        {
            float t = fr.Time;
            var sw = System.Diagnostics.Stopwatch.StartNew();
            r.Render(0, 0, w, h, 0, fr, fbo);
            GL.Finish();
            double ms = sw.Elapsed.TotalMilliseconds;
            GL.BindFramebuffer(GL.FRAMEBUFFER, fbo);
            GL.PixelStorei(GL.PACK_ALIGNMENT, 1);
            fixed (byte* p = px) GL.ReadPixels(0, 0, w, h, GL.BGRA, GL.UNSIGNED_BYTE, p);
            using var bmp = new Bitmap(w, h, PixelFormat.Format32bppArgb);
            var bd = bmp.LockBits(new Rectangle(0, 0, w, h), ImageLockMode.WriteOnly, PixelFormat.Format32bppArgb);
            for (int y = 0; y < h; y++)
            {
                int src = (h - 1 - y) * w * 4;
                System.Runtime.InteropServices.Marshal.Copy(px, src, bd.Scan0 + y * bd.Stride, w * 4);
            }
            bmp.UnlockBits(bd);
            string file = seq ? $"{outp}_{idx++:00000}.png" : $"{outp}_s{scene}_t{t:0}.png";
            bmp.Save(file, ImageFormat.Png);
            Log.Write($"保存 {file}（描画 {ms:0.0} ms）");
        }
        r.Dispose();
        N.wglMakeCurrent(IntPtr.Zero, IntPtr.Zero);
        N.wglDeleteContext(rc);
        N.DestroyWindow(hwnd);
        return 0;
    }
}
