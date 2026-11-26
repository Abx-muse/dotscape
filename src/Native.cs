using System.Runtime.InteropServices;

namespace Dotscape;

static class N
{
    public const uint WS_CHILD = 0x40000000, WS_POPUP = 0x80000000, WS_VISIBLE = 0x10000000,
        WS_OVERLAPPEDWINDOW = 0x00CF0000, WS_CLIPSIBLINGS = 0x04000000, WS_CLIPCHILDREN = 0x02000000;
    public const uint WS_EX_TOOLWINDOW = 0x80, WS_EX_LAYERED = 0x80000, WS_EX_NOACTIVATE = 0x08000000,
        WS_EX_NOREDIRECTIONBITMAP = 0x00200000, WS_EX_TOPMOST = 0x8, WS_EX_TRANSPARENT = 0x20;
    public const int GWL_STYLE = -16, GWL_EXSTYLE = -20;
    public const uint SWP_NOSIZE = 1, SWP_NOMOVE = 2, SWP_NOZORDER = 4, SWP_NOACTIVATE = 0x10,
        SWP_FRAMECHANGED = 0x20, SWP_SHOWWINDOW = 0x40;
    public const uint WM_DESTROY = 2, WM_CLOSE = 0x10, WM_PAINT = 0xF, WM_ERASEBKGND = 0x14,
        WM_KEYDOWN = 0x100, WM_SYSKEYDOWN = 0x104, WM_LBUTTONDBLCLK = 0x203, WM_NCHITTEST = 0x84;
    public const int CW_USEDEFAULT = unchecked((int)0x80000000);
    public const uint CS_OWNDC = 0x20, CS_DBLCLKS = 0x8, CS_HREDRAW = 2, CS_VREDRAW = 1;
    public const uint LWA_ALPHA = 2;
    public const uint SMTO_NORMAL = 0;

    public delegate IntPtr WndProc(IntPtr h, uint m, IntPtr w, IntPtr l);
    public delegate bool EnumProc(IntPtr h, IntPtr l);

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct WNDCLASSEX
    {
        public uint cbSize, style;
        public IntPtr lpfnWndProc;
        public int cbClsExtra, cbWndExtra;
        public IntPtr hInstance, hIcon, hCursor, hbrBackground;
        public string lpszMenuName, lpszClassName;
        public IntPtr hIconSm;
    }

    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; public int W => R - L; public int H => B - T; }
    [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X, Y; }

    [StructLayout(LayoutKind.Sequential)]
    public struct PIXELFORMATDESCRIPTOR
    {
        public ushort nSize, nVersion;
        public uint dwFlags;
        public byte iPixelType, cColorBits, cRedBits, cRedShift, cGreenBits, cGreenShift, cBlueBits, cBlueShift,
            cAlphaBits, cAlphaShift, cAccumBits, cAccumRedBits, cAccumGreenBits, cAccumBlueBits, cAccumAlphaBits,
            cDepthBits, cStencilBits, cAuxBuffers, iLayerType, bReserved;
        public uint dwLayerMask, dwVisibleMask, dwDamageMask;
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)] public static extern ushort RegisterClassExW(ref WNDCLASSEX wc);
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    public static extern IntPtr CreateWindowExW(uint ex, string cls, string name, uint style, int x, int y, int w, int h, IntPtr parent, IntPtr menu, IntPtr inst, IntPtr param);
    [DllImport("user32.dll")] public static extern IntPtr DefWindowProcW(IntPtr h, uint m, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] public static extern bool DestroyWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
    [DllImport("user32.dll")] public static extern IntPtr GetDC(IntPtr h);
    [DllImport("user32.dll")] public static extern int ReleaseDC(IntPtr h, IntPtr dc);
    [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] public static extern bool ValidateRect(IntPtr h, IntPtr r);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int w, int hh, uint flags);
    [DllImport("user32.dll")] public static extern IntPtr SetParent(IntPtr h, IntPtr parent);
    [DllImport("user32.dll")] public static extern IntPtr GetParent(IntPtr h);
    [DllImport("user32.dll")] public static extern IntPtr GetAncestor(IntPtr h, uint flags);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindowW(string cls, string name);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindowExW(IntPtr parent, IntPtr after, string cls, string name);
    [DllImport("user32.dll")] public static extern IntPtr SendMessageTimeoutW(IntPtr h, uint msg, IntPtr w, IntPtr l, uint flags, uint timeout, out IntPtr result);
    [DllImport("user32.dll")] public static extern IntPtr GetWindowLongPtrW(IntPtr h, int idx);
    [DllImport("user32.dll")] public static extern IntPtr SetWindowLongPtrW(IntPtr h, int idx, IntPtr v);
    [DllImport("user32.dll")] public static extern bool SetLayeredWindowAttributes(IntPtr h, uint key, byte alpha, uint flags);
    [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")] public static extern bool IsZoomed(IntPtr h);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassNameW(IntPtr h, System.Text.StringBuilder sb, int max);
    [DllImport("user32.dll")] public static extern bool ClientToScreen(IntPtr h, ref POINT p);
    [DllImport("user32.dll")] public static extern int GetSystemMetrics(int i);
    [DllImport("user32.dll")] public static extern IntPtr LoadCursorW(IntPtr inst, IntPtr id);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern bool RedrawWindow(IntPtr h, IntPtr rc, IntPtr rgn, uint flags);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr GetModuleHandleW(string name);
    [DllImport("gdi32.dll")] public static extern int ChoosePixelFormat(IntPtr dc, ref PIXELFORMATDESCRIPTOR pfd);
    [DllImport("gdi32.dll", SetLastError = true)] public static extern bool SetPixelFormat(IntPtr dc, int fmt, ref PIXELFORMATDESCRIPTOR pfd);
    [DllImport("gdi32.dll")] public static extern bool SwapBuffers(IntPtr dc);
    [DllImport("opengl32.dll")] public static extern IntPtr wglCreateContext(IntPtr dc);
    [DllImport("opengl32.dll")] public static extern bool wglMakeCurrent(IntPtr dc, IntPtr rc);
    [DllImport("opengl32.dll")] public static extern bool wglDeleteContext(IntPtr rc);
    [DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr h, int attr, out int value, int size);
    [DllImport("winmm.dll")] public static extern uint timeBeginPeriod(uint ms);
    [DllImport("winmm.dll")] public static extern uint timeEndPeriod(uint ms);

    public static uint Style(IntPtr h) => (uint)(long)GetWindowLongPtrW(h, GWL_STYLE);
    public static uint ExStyle(IntPtr h) => (uint)(long)GetWindowLongPtrW(h, GWL_EXSTYLE);
    public static void SetStyle(IntPtr h, uint s) => SetWindowLongPtrW(h, GWL_STYLE, (IntPtr)(long)s);
    public static void SetExStyle(IntPtr h, uint s) => SetWindowLongPtrW(h, GWL_EXSTYLE, (IntPtr)(long)s);

    public static string ClassName(IntPtr h)
    {
        var sb = new System.Text.StringBuilder(128);
        GetClassNameW(h, sb, sb.Capacity);
        return sb.ToString();
    }
}

/// <summary>OpenGL を描くための素の Win32 ウィンドウ。</summary>
static class GlWindow
{
    const string ClassName = "DotscapeGL";
    static readonly N.WndProc proc = WndProc;
    static bool registered;

    public static event Action<IntPtr, int> KeyDown;
    public static event Action<IntPtr> CloseRequested;
    public static event Action<IntPtr> DoubleClick;

    public static IntPtr Create(uint style, uint ex, int x, int y, int w, int h, IntPtr parent, string title = "Dotscape", bool pixelFormat = true)
    {
        IntPtr inst = N.GetModuleHandleW(null);
        if (!registered)
        {
            var wc = new N.WNDCLASSEX
            {
                cbSize = (uint)Marshal.SizeOf<N.WNDCLASSEX>(),
                style = N.CS_OWNDC | N.CS_DBLCLKS | N.CS_HREDRAW | N.CS_VREDRAW,
                lpfnWndProc = Marshal.GetFunctionPointerForDelegate(proc),
                hInstance = inst,
                hCursor = N.LoadCursorW(IntPtr.Zero, (IntPtr)32512),
                hIcon = AppIcon.Big?.Handle ?? IntPtr.Zero,
                hIconSm = AppIcon.Small?.Handle ?? IntPtr.Zero,
                lpszClassName = ClassName,
            };
            if (N.RegisterClassExW(ref wc) == 0) throw new Exception("RegisterClassEx 失敗 " + Marshal.GetLastWin32Error());
            registered = true;
        }
        IntPtr hwnd = N.CreateWindowExW(ex, ClassName, title, style, x, y, w, h, parent, IntPtr.Zero, inst, IntPtr.Zero);
        if (hwnd == IntPtr.Zero) throw new Exception("CreateWindowEx 失敗 " + Marshal.GetLastWin32Error());
        if (pixelFormat) SetupPixelFormat(hwnd);
        return hwnd;
    }

    /// <summary>窓の種類（子・レイヤード）を決め終えてから呼ぶ。あとから種類を変えると GL の絵が出なくなる。</summary>
    public static void SetupPixelFormat(IntPtr hwnd)
    {
        IntPtr dc = N.GetDC(hwnd);
        var pfd = new N.PIXELFORMATDESCRIPTOR
        {
            nSize = (ushort)Marshal.SizeOf<N.PIXELFORMATDESCRIPTOR>(),
            nVersion = 1,
            dwFlags = 0x4 | 0x20 | 0x1, // DRAW_TO_WINDOW | SUPPORT_OPENGL | DOUBLEBUFFER
            iPixelType = 0,
            cColorBits = 32,
            cAlphaBits = 8,
            cDepthBits = 0,
        };
        int fmt = N.ChoosePixelFormat(dc, ref pfd);
        if (fmt == 0 || !N.SetPixelFormat(dc, fmt, ref pfd)) throw new Exception("SetPixelFormat 失敗");
    }

    static IntPtr WndProc(IntPtr h, uint m, IntPtr w, IntPtr l)
    {
        switch (m)
        {
            case N.WM_ERASEBKGND: return (IntPtr)1;
            case N.WM_PAINT: N.ValidateRect(h, IntPtr.Zero); return IntPtr.Zero;
            case N.WM_CLOSE: CloseRequested?.Invoke(h); return IntPtr.Zero;
            case N.WM_KEYDOWN:
            case N.WM_SYSKEYDOWN:
                KeyDown?.Invoke(h, (int)(long)w);
                if (m == N.WM_KEYDOWN) return IntPtr.Zero;
                break;
            case N.WM_LBUTTONDBLCLK: DoubleClick?.Invoke(h); return IntPtr.Zero;
        }
        return N.DefWindowProcW(h, m, w, l);
    }
}
