using System.Runtime.InteropServices;
using System.Text;

namespace Dotscape;

/// <summary>opengl32.dll と wglGetProcAddress から関数ポインタを引く最小ローダー。</summary>
static unsafe class GL
{
    public const uint TEXTURE_2D = 0x0DE1, TEXTURE_MIN_FILTER = 0x2801, TEXTURE_MAG_FILTER = 0x2800,
        LINEAR = 0x2601, LINEAR_MIPMAP_LINEAR = 0x2703, TEXTURE_WRAP_S = 0x2802, TEXTURE_WRAP_T = 0x2803,
        CLAMP_TO_EDGE = 0x812F, RGBA = 0x1908, RGBA16F = 0x881A, RGBA8 = 0x8058, FLOAT = 0x1406,
        UNSIGNED_BYTE = 0x1401, FRAMEBUFFER = 0x8D40, COLOR_ATTACHMENT0 = 0x8CE0,
        FRAMEBUFFER_COMPLETE = 0x8CD5, COLOR_BUFFER_BIT = 0x4000, TRIANGLES = 4,
        VERTEX_SHADER = 0x8B31, FRAGMENT_SHADER = 0x8B30, COMPILE_STATUS = 0x8B81, LINK_STATUS = 0x8B82,
        INFO_LOG_LENGTH = 0x8B84, TEXTURE0 = 0x84C0, VENDOR = 0x1F00, RENDERER = 0x1F01, VERSION = 0x1F02,
        PACK_ALIGNMENT = 0x0D05, BGRA = 0x80E1, NEAREST = 0x2600, BLEND = 0x0BE2, ONE = 1,
        ONE_MINUS_SRC_ALPHA = 0x0303, UNPACK_ALIGNMENT = 0x0CF5;

    public static delegate* unmanaged<uint, void> Enable;
    public static delegate* unmanaged<uint, void> Disable;
    public static delegate* unmanaged<uint, uint, void> BlendFunc;

    public static delegate* unmanaged<int, int, int, int, void> Viewport;
    public static delegate* unmanaged<float, float, float, float, void> ClearColor;
    public static delegate* unmanaged<uint, void> Clear;
    public static delegate* unmanaged<uint, byte*> GetString;
    public static delegate* unmanaged<int, uint*, void> GenTextures;
    public static delegate* unmanaged<int, uint*, void> DeleteTextures;
    public static delegate* unmanaged<uint, uint, void> BindTexture;
    public static delegate* unmanaged<uint, int, int, int, int, int, uint, uint, void*, void> TexImage2D;
    public static delegate* unmanaged<uint, uint, int, void> TexParameteri;
    public static delegate* unmanaged<uint, int, int, void> DrawArrays;
    public static delegate* unmanaged<int, int, int, int, uint, uint, void*, void> ReadPixels;
    public static delegate* unmanaged<uint, int, void> PixelStorei;
    public static delegate* unmanaged<void> Finish;
    public static delegate* unmanaged<uint> GetError;
    public static delegate* unmanaged<uint, uint> CreateShader;
    public static delegate* unmanaged<uint, int, byte**, int*, void> ShaderSource;
    public static delegate* unmanaged<uint, void> CompileShader;
    public static delegate* unmanaged<uint, uint, int*, void> GetShaderiv;
    public static delegate* unmanaged<uint, int, int*, byte*, void> GetShaderInfoLog;
    public static delegate* unmanaged<uint, void> DeleteShader;
    public static delegate* unmanaged<uint> CreateProgram;
    public static delegate* unmanaged<uint, uint, void> AttachShader;
    public static delegate* unmanaged<uint, void> LinkProgram;
    public static delegate* unmanaged<uint, uint, int*, void> GetProgramiv;
    public static delegate* unmanaged<uint, int, int*, byte*, void> GetProgramInfoLog;
    public static delegate* unmanaged<uint, void> UseProgram;
    public static delegate* unmanaged<uint, void> DeleteProgram;
    public static delegate* unmanaged<uint, byte*, int> GetUniformLocation;
    public static delegate* unmanaged<int, float, void> Uniform1f;
    public static delegate* unmanaged<int, float, float, void> Uniform2f;
    public static delegate* unmanaged<int, int, void> Uniform1i;
    public static delegate* unmanaged<int, uint*, void> GenFramebuffers;
    public static delegate* unmanaged<int, uint*, void> DeleteFramebuffers;
    public static delegate* unmanaged<uint, uint, void> BindFramebuffer;
    public static delegate* unmanaged<uint, uint, uint, uint, int, void> FramebufferTexture2D;
    public static delegate* unmanaged<uint, uint> CheckFramebufferStatus;
    public static delegate* unmanaged<int, uint*, void> GenVertexArrays;
    public static delegate* unmanaged<int, uint*, void> DeleteVertexArrays;
    public static delegate* unmanaged<uint, void> BindVertexArray;
    public static delegate* unmanaged<uint, void> ActiveTexture;
    public static delegate* unmanaged<uint, void> GenerateMipmap;
    public static delegate* unmanaged<int, int> SwapIntervalEXT;

    static IntPtr lib;

    [DllImport("opengl32.dll", CharSet = CharSet.Ansi)] static extern IntPtr wglGetProcAddress(string name);
    [DllImport("kernel32.dll", CharSet = CharSet.Ansi)] static extern IntPtr GetProcAddress(IntPtr h, string name);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern IntPtr LoadLibraryW(string name);

    static IntPtr P(string name, bool optional = false)
    {
        IntPtr p = wglGetProcAddress(name);
        long v = (long)p;
        if (v >= -1 && v <= 3) p = GetProcAddress(lib, name);
        if (p == IntPtr.Zero && !optional) throw new Exception("GL 関数が見つからない: " + name);
        return p;
    }

    public static void Load()
    {
        lib = LoadLibraryW("opengl32.dll");
        Viewport = (delegate* unmanaged<int, int, int, int, void>)P("glViewport");
        ClearColor = (delegate* unmanaged<float, float, float, float, void>)P("glClearColor");
        Clear = (delegate* unmanaged<uint, void>)P("glClear");
        GetString = (delegate* unmanaged<uint, byte*>)P("glGetString");
        GenTextures = (delegate* unmanaged<int, uint*, void>)P("glGenTextures");
        DeleteTextures = (delegate* unmanaged<int, uint*, void>)P("glDeleteTextures");
        BindTexture = (delegate* unmanaged<uint, uint, void>)P("glBindTexture");
        TexImage2D = (delegate* unmanaged<uint, int, int, int, int, int, uint, uint, void*, void>)P("glTexImage2D");
        TexParameteri = (delegate* unmanaged<uint, uint, int, void>)P("glTexParameteri");
        DrawArrays = (delegate* unmanaged<uint, int, int, void>)P("glDrawArrays");
        ReadPixels = (delegate* unmanaged<int, int, int, int, uint, uint, void*, void>)P("glReadPixels");
        PixelStorei = (delegate* unmanaged<uint, int, void>)P("glPixelStorei");
        Finish = (delegate* unmanaged<void>)P("glFinish");
        GetError = (delegate* unmanaged<uint>)P("glGetError");
        CreateShader = (delegate* unmanaged<uint, uint>)P("glCreateShader");
        ShaderSource = (delegate* unmanaged<uint, int, byte**, int*, void>)P("glShaderSource");
        CompileShader = (delegate* unmanaged<uint, void>)P("glCompileShader");
        GetShaderiv = (delegate* unmanaged<uint, uint, int*, void>)P("glGetShaderiv");
        GetShaderInfoLog = (delegate* unmanaged<uint, int, int*, byte*, void>)P("glGetShaderInfoLog");
        DeleteShader = (delegate* unmanaged<uint, void>)P("glDeleteShader");
        CreateProgram = (delegate* unmanaged<uint>)P("glCreateProgram");
        AttachShader = (delegate* unmanaged<uint, uint, void>)P("glAttachShader");
        LinkProgram = (delegate* unmanaged<uint, void>)P("glLinkProgram");
        GetProgramiv = (delegate* unmanaged<uint, uint, int*, void>)P("glGetProgramiv");
        GetProgramInfoLog = (delegate* unmanaged<uint, int, int*, byte*, void>)P("glGetProgramInfoLog");
        UseProgram = (delegate* unmanaged<uint, void>)P("glUseProgram");
        DeleteProgram = (delegate* unmanaged<uint, void>)P("glDeleteProgram");
        GetUniformLocation = (delegate* unmanaged<uint, byte*, int>)P("glGetUniformLocation");
        Uniform1f = (delegate* unmanaged<int, float, void>)P("glUniform1f");
        Uniform2f = (delegate* unmanaged<int, float, float, void>)P("glUniform2f");
        Uniform1i = (delegate* unmanaged<int, int, void>)P("glUniform1i");
        GenFramebuffers = (delegate* unmanaged<int, uint*, void>)P("glGenFramebuffers");
        DeleteFramebuffers = (delegate* unmanaged<int, uint*, void>)P("glDeleteFramebuffers");
        BindFramebuffer = (delegate* unmanaged<uint, uint, void>)P("glBindFramebuffer");
        FramebufferTexture2D = (delegate* unmanaged<uint, uint, uint, uint, int, void>)P("glFramebufferTexture2D");
        CheckFramebufferStatus = (delegate* unmanaged<uint, uint>)P("glCheckFramebufferStatus");
        GenVertexArrays = (delegate* unmanaged<int, uint*, void>)P("glGenVertexArrays");
        DeleteVertexArrays = (delegate* unmanaged<int, uint*, void>)P("glDeleteVertexArrays");
        BindVertexArray = (delegate* unmanaged<uint, void>)P("glBindVertexArray");
        ActiveTexture = (delegate* unmanaged<uint, void>)P("glActiveTexture");
        GenerateMipmap = (delegate* unmanaged<uint, void>)P("glGenerateMipmap");
        SwapIntervalEXT = (delegate* unmanaged<int, int>)P("wglSwapIntervalEXT", optional: true);
        Enable = (delegate* unmanaged<uint, void>)P("glEnable");
        Disable = (delegate* unmanaged<uint, void>)P("glDisable");
        BlendFunc = (delegate* unmanaged<uint, uint, void>)P("glBlendFunc");
    }

    public static string Str(uint name)
    {
        byte* s = GetString(name);
        return s == null ? "?" : Marshal.PtrToStringAnsi((IntPtr)s);
    }

    public static int Uni(uint prog, string name)
    {
        byte[] b = Encoding.ASCII.GetBytes(name + "\0");
        fixed (byte* p = b) return GetUniformLocation(prog, p);
    }

    static uint Compile(uint type, string src)
    {
        uint sh = CreateShader(type);
        byte[] b = Encoding.UTF8.GetBytes(src);
        fixed (byte* p = b)
        {
            byte* pp = p;
            int len = b.Length;
            ShaderSource(sh, 1, &pp, &len);
        }
        CompileShader(sh);
        int ok;
        GetShaderiv(sh, COMPILE_STATUS, &ok);
        if (ok == 0)
        {
            int n;
            GetShaderiv(sh, INFO_LOG_LENGTH, &n);
            byte[] log = new byte[Math.Max(n, 1)];
            fixed (byte* lp = log) GetShaderInfoLog(sh, log.Length, null, lp);
            throw new Exception("シェーダーのコンパイル失敗:\n" + Encoding.UTF8.GetString(log));
        }
        return sh;
    }

    public static uint Program(string vs, string fs)
    {
        uint v = Compile(VERTEX_SHADER, vs), f = Compile(FRAGMENT_SHADER, fs);
        uint pr = CreateProgram();
        AttachShader(pr, v);
        AttachShader(pr, f);
        LinkProgram(pr);
        int ok;
        GetProgramiv(pr, LINK_STATUS, &ok);
        DeleteShader(v);
        DeleteShader(f);
        if (ok == 0)
        {
            int n;
            GetProgramiv(pr, INFO_LOG_LENGTH, &n);
            byte[] log = new byte[Math.Max(n, 1)];
            fixed (byte* lp = log) GetProgramInfoLog(pr, log.Length, null, lp);
            throw new Exception("シェーダーのリンク失敗:\n" + Encoding.UTF8.GetString(log));
        }
        return pr;
    }
}
