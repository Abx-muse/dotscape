using System.Runtime.InteropServices;

namespace Dotscape;

/// <summary>
/// --embed-test: 壁紙の層に描き方の違う四角を4つ並べ、どれが見えるかを確かめる。
///   赤 = レイヤード + GDI / 緑 = 通常 + GDI / 青 = 通常 + OpenGL / 黄 = レイヤード + OpenGL
/// </summary>
static unsafe class EmbedTest
{
    static readonly Dictionary<IntPtr, uint> colors = new();
    static readonly N.WndProc proc = Proc;

    [DllImport("user32.dll")] static extern IntPtr BeginPaint(IntPtr h, byte[] ps);
    [DllImport("user32.dll")] static extern bool EndPaint(IntPtr h, byte[] ps);
    [DllImport("user32.dll")] static extern int FillRect(IntPtr dc, ref N.RECT r, IntPtr br);
    [DllImport("gdi32.dll")] static extern IntPtr CreateSolidBrush(uint c);
    [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr o);

    static IntPtr Proc(IntPtr h, uint m, IntPtr w, IntPtr l)
    {
        if (m == N.WM_PAINT && colors.TryGetValue(h, out uint c))
        {
            var ps = new byte[72];
            IntPtr dc = BeginPaint(h, ps);
            N.GetClientRect(h, out var r);
            IntPtr br = CreateSolidBrush(c);
            FillRect(dc, ref r, br);
            DeleteObject(br);
            EndPaint(h, ps);
            return IntPtr.Zero;
        }
        if (m == N.WM_ERASEBKGND) return (IntPtr)1;
        return N.DefWindowProcW(h, m, w, l);
    }

    public static int Run()
    {
        IntPtr inst = N.GetModuleHandleW(null);
        var wc = new N.WNDCLASSEX
        {
            cbSize = (uint)Marshal.SizeOf<N.WNDCLASSEX>(),
            style = N.CS_OWNDC,
            lpfnWndProc = Marshal.GetFunctionPointerForDelegate(proc),
            hInstance = inst,
            lpszClassName = "DotscapeTest",
        };
        N.RegisterClassExW(ref wc);

        IntPtr progman = N.FindWindowW("Progman", null);
        IntPtr defView = N.FindWindowExW(progman, IntPtr.Zero, "SHELLDLL_DefView", null);
        IntPtr worker = N.FindWindowExW(progman, IntPtr.Zero, "WorkerW", null);
        var o = new N.POINT();
        N.ClientToScreen(progman, ref o);
        Log.Write($"test: progman={progman:X} defView={defView:X} worker={worker:X}");

        var gl = new List<(IntPtr hwnd, IntPtr dc, IntPtr rc, float r, float g, float b)>();
        // (layered, useGL, BGR color)
        var specs = new (bool layered, bool useGl, uint color, float r, float g, float b)[]
        {
            (true, false, 0x0000FF, 0, 0, 0),   // 赤
            (false, false, 0x00FF00, 0, 0, 0),  // 緑
            (false, true, 0, 0.1f, 0.3f, 1f),   // 青
            (true, true, 0, 1f, 0.9f, 0.1f),    // 黄
        };
        for (int i = 0; i < specs.Length; i++)
        {
            var sp = specs[i];
            int x = 300 + i * 340, y = 300;
            IntPtr h = N.CreateWindowExW(sp.layered ? N.WS_EX_LAYERED : 0, "DotscapeTest", "t", N.WS_CHILD | N.WS_CLIPSIBLINGS,
                x - o.X, y - o.Y, 300, 220, progman, IntPtr.Zero, inst, IntPtr.Zero);
            Log.Write($"test win[{i}] layered={sp.layered} gl={sp.useGl} hwnd={h:X}");
            if (sp.layered) N.SetLayeredWindowAttributes(h, 0, 255, N.LWA_ALPHA);
            if (!sp.useGl) colors[h] = sp.color;
            N.SetWindowPos(h, defView, 0, 0, 0, 0, N.SWP_NOMOVE | N.SWP_NOSIZE | N.SWP_NOACTIVATE | N.SWP_SHOWWINDOW);
            if (sp.useGl)
            {
                IntPtr dc = N.GetDC(h);
                var pfd = new N.PIXELFORMATDESCRIPTOR { nSize = (ushort)Marshal.SizeOf<N.PIXELFORMATDESCRIPTOR>(), nVersion = 1, dwFlags = 0x25, cColorBits = 32, cAlphaBits = 8 };
                int fmt = N.ChoosePixelFormat(dc, ref pfd);
                bool okPf = N.SetPixelFormat(dc, fmt, ref pfd);
                int e1 = Marshal.GetLastWin32Error();
                IntPtr rc = N.wglCreateContext(dc);
                Log.Write($"test gl[{i}] hwnd={h:X} dc={dc:X} fmt={fmt} setpf={okPf} err={e1} rc={rc:X}");
                gl.Add((h, dc, rc, sp.r, sp.g, sp.b));
            }
        }
        if (worker != IntPtr.Zero)
        {
            // 一番下の WorkerW を最背面へ（すでにそうなっているはず）
        }

        var sw = System.Diagnostics.Stopwatch.StartNew();
        bool loaded = false;
        while (sw.Elapsed.TotalSeconds < 600)
        {
            Application.DoEvents();
            foreach (var g in gl)
            {
                bool mc = N.wglMakeCurrent(g.dc, g.rc);
                if (!loaded) { Log.Write($"makeCurrent={mc}"); if (!mc) continue; GL.Load(); loaded = true; }
                if (!mc) continue;
                float k = 0.75f + 0.25f * MathF.Sin((float)sw.Elapsed.TotalSeconds * 3f);
                GL.ClearColor(g.r * k, g.g * k, g.b * k, 1);
                GL.Clear(GL.COLOR_BUFFER_BIT);
                N.SwapBuffers(g.dc);
            }
            Thread.Sleep(30);
        }
        N.wglMakeCurrent(IntPtr.Zero, IntPtr.Zero);
        return 0;
    }
}
