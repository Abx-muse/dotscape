namespace Dotscape;

/// <summary>
/// ウィンドウをデスクトップのアイコンの裏（壁紙の層）に差し込む。
/// Windows 11 24H2 以降は Progman が WS_EX_NOREDIRECTIONBITMAP を持ち、
/// WorkerW と SHELLDLL_DefView が Progman の子になる（raised desktop）。
/// この形では子窓がレイヤードでないと何も映らない（exe のマニフェストに Win8 以降の宣言が要る）。
/// しかも OpenGL のピクセル形式は「子・レイヤード」になった後で設定しないと絵が出ない。
/// なので、親を探す → その子として最初から作る → 置く → ピクセル形式、の順で使う。
/// </summary>
static class Desktop
{
    public sealed class Target
    {
        public IntPtr Progman, Parent, DefView, Worker;
        public bool Raised;
        public int X, Y, W, H; // 親のクライアント座標
    }

    public static IntPtr Progman { get; private set; }
    public static IntPtr Parent { get; private set; }
    public static string Info { get; private set; } = "";

    static void Spawn(IntPtr progman) =>
        N.SendMessageTimeoutW(progman, 0x052C, (IntPtr)0xD, (IntPtr)1, N.SMTO_NORMAL, 1000, out _);

    static IntPtr FindLegacyWorker()
    {
        IntPtr found = IntPtr.Zero;
        N.EnumWindows((h, l) =>
        {
            if (N.FindWindowExW(h, IntPtr.Zero, "SHELLDLL_DefView", null) != IntPtr.Zero)
            {
                IntPtr w = N.FindWindowExW(IntPtr.Zero, h, "WorkerW", null);
                if (w != IntPtr.Zero) { found = w; return false; }
            }
            return true;
        }, IntPtr.Zero);
        return found;
    }

    /// <summary>貼り先を探す。virt は覆いたい範囲（画面座標）。</summary>
    public static Target Find(Rectangle virt)
    {
        IntPtr progman = N.FindWindowW("Progman", null);
        if (progman == IntPtr.Zero) { Info = "Progman が無い"; return null; }
        var t = new Target { Progman = progman, Raised = (N.ExStyle(progman) & N.WS_EX_NOREDIRECTIONBITMAP) != 0 };
        if (t.Raised)
        {
            t.DefView = N.FindWindowExW(progman, IntPtr.Zero, "SHELLDLL_DefView", null);
            t.Worker = N.FindWindowExW(progman, IntPtr.Zero, "WorkerW", null);
            if (t.Worker == IntPtr.Zero)
            {
                Spawn(progman);
                t.Worker = N.FindWindowExW(progman, IntPtr.Zero, "WorkerW", null);
            }
            t.Parent = progman;
        }
        else
        {
            t.Parent = FindLegacyWorker();
            if (t.Parent == IntPtr.Zero) { Spawn(progman); t.Parent = FindLegacyWorker(); }
            if (t.Parent == IntPtr.Zero) { Info = "WorkerW が見つからない"; return null; }
        }
        var o = new N.POINT();
        N.ClientToScreen(t.Parent, ref o);
        t.X = virt.X - o.X; t.Y = virt.Y - o.Y; t.W = virt.Width; t.H = virt.Height;
        return t;
    }

    public static uint ChildStyle => N.WS_CHILD | N.WS_CLIPSIBLINGS;
    public static uint ChildExStyle(Target t) => (t.Raised ? N.WS_EX_LAYERED : 0) | N.WS_EX_NOACTIVATE;

    /// <summary>Find の親の子として作った窓を、アイコン層の真下に置いて表示する。</summary>
    public static void Place(IntPtr hwnd, Target t)
    {
        if (t.Raised)
        {
            N.SetLayeredWindowAttributes(hwnd, 0, 255, N.LWA_ALPHA);
            N.SetWindowPos(hwnd, t.DefView, t.X, t.Y, t.W, t.H, N.SWP_NOACTIVATE | N.SWP_SHOWWINDOW);
            if (t.Worker != IntPtr.Zero)
                N.SetWindowPos(t.Worker, hwnd, 0, 0, 0, 0, N.SWP_NOMOVE | N.SWP_NOSIZE | N.SWP_NOACTIVATE);
            Info = $"raised desktop: defView={t.DefView:X} worker={t.Worker:X} at=({t.X},{t.Y}) {t.W}x{t.H}";
        }
        else
        {
            N.SetWindowPos(hwnd, IntPtr.Zero, t.X, t.Y, t.W, t.H, N.SWP_NOACTIVATE | N.SWP_SHOWWINDOW | N.SWP_NOZORDER);
            Info = $"legacy WorkerW={t.Parent:X} at=({t.X},{t.Y}) {t.W}x{t.H}";
        }
        Progman = t.Progman;
        Parent = t.Parent;
    }

    /// <summary>エクスプローラーの再起動などで親が変わっていないか。</summary>
    public static bool StillEmbedded(IntPtr hwnd)
    {
        if (!N.IsWindow(hwnd) || !N.IsWindow(Parent)) return false;
        if (N.GetParent(hwnd) != Parent) return false;
        return N.FindWindowW("Progman", null) == Progman;
    }

    /// <summary>終了後に壁紙を描き直させる。</summary>
    public static void Repaint()
    {
        IntPtr progman = N.FindWindowW("Progman", null);
        if (progman != IntPtr.Zero) N.RedrawWindow(progman, IntPtr.Zero, IntPtr.Zero, 0x0001 | 0x0004 | 0x0080 | 0x0100);
    }
}
