using System.Diagnostics;
using System.Runtime.InteropServices;

namespace Dotscape;

/// <summary>描画ウィンドウと描画スレッドを持つ。UI スレッドから Start/Stop する。</summary>
sealed class Engine
{
    public readonly Settings S;
    public IntPtr Hwnd { get; private set; }
    public bool Wallpaper { get; private set; }
    public bool Fullscreen { get; private set; }
    public string LastError { get; private set; }

    Thread thread;
    volatile bool stopFlag;
    N.RECT savedRect;
    uint savedStyle;

    // 描画スレッドの状態（シーンの切り替えはここで補間する）
    double sceneTime = 37.0;
    int curScene = -1, nextScene = -1;
    double mixT, cycleClock;
    volatile int forceNext; // 順番モードで「次へ」

    /// <summary>壁紙に重ねて描く操作パネル（壁紙モードだけ）</summary>
    public Widget Widget;

    public Engine(Settings s) { S = s; }

    [DllImport("user32.dll")] static extern IntPtr MonitorFromPoint(System.Drawing.Point pt, uint flags);
    [DllImport("shcore.dll")] static extern int GetDpiForMonitor(IntPtr mon, int type, out uint x, out uint y);

    static float DpiScale(Rectangle b)
    {
        try
        {
            IntPtr m = MonitorFromPoint(new System.Drawing.Point(b.X + b.Width / 2, b.Y + b.Height / 2), 2);
            if (GetDpiForMonitor(m, 0, out uint x, out _) == 0) return x / 96f;
        }
        catch { }
        return 1f;
    }

    public bool Start(bool wallpaper)
    {
        Stop();
        Wallpaper = wallpaper;
        Fullscreen = false;
        LastError = null;
        if (wallpaper)
        {
            Rectangle v = SystemInformation.VirtualScreen;
            var t = Desktop.Find(v);
            if (t == null) { LastError = Desktop.Info; return false; }
            try
            {
                Hwnd = GlWindow.Create(Desktop.ChildStyle, Desktop.ChildExStyle(t), t.X, t.Y, t.W, t.H, t.Parent, pixelFormat: false);
                Desktop.Place(Hwnd, t);
                GlWindow.SetupPixelFormat(Hwnd);
            }
            catch (Exception ex)
            {
                LastError = ex.Message;
                if (Hwnd != IntPtr.Zero) N.DestroyWindow(Hwnd);
                Hwnd = IntPtr.Zero;
                return false;
            }
            Log.Write("壁紙に埋め込み: " + Desktop.Info);
        }
        else
        {
            Hwnd = GlWindow.Create(N.WS_OVERLAPPEDWINDOW | N.WS_CLIPCHILDREN, 0, N.CW_USEDEFAULT, N.CW_USEDEFAULT, 1280, 760, IntPtr.Zero);
            N.ShowWindow(Hwnd, 1);
            N.SetForegroundWindow(Hwnd);
        }
        stopFlag = false;
        thread = new Thread(RenderLoop) { IsBackground = true, Name = "render" };
        thread.Start();
        return true;
    }

    public void Stop()
    {
        if (thread != null)
        {
            stopFlag = true;
            thread.Join(3000);
            thread = null;
        }
        if (Hwnd != IntPtr.Zero)
        {
            N.DestroyWindow(Hwnd);
            Hwnd = IntPtr.Zero;
            if (Wallpaper) Desktop.Repaint();
        }
    }

    public void Next() => forceNext = 1;

    public void ToggleFullscreen()
    {
        if (Wallpaper || Hwnd == IntPtr.Zero) return;
        if (!Fullscreen)
        {
            N.GetWindowRect(Hwnd, out savedRect);
            savedStyle = N.Style(Hwnd);
            var b = Screen.FromHandle(Hwnd).Bounds;
            N.SetStyle(Hwnd, N.WS_POPUP | N.WS_VISIBLE);
            N.SetWindowPos(Hwnd, IntPtr.Zero, b.X, b.Y, b.Width, b.Height, N.SWP_FRAMECHANGED | N.SWP_SHOWWINDOW);
            Fullscreen = true;
            Cursor.Hide();
        }
        else
        {
            N.SetStyle(Hwnd, savedStyle);
            N.SetWindowPos(Hwnd, IntPtr.Zero, savedRect.L, savedRect.T, savedRect.W, savedRect.H, N.SWP_FRAMECHANGED | N.SWP_SHOWWINDOW);
            Fullscreen = false;
            Cursor.Show();
        }
    }

    // ---------------- 描画スレッド ----------------

    struct Mon { public Rectangle Bounds, Work; public float Dpi; public bool Covered; }

    void RenderLoop()
    {
        IntPtr hwnd = Hwnd;
        IntPtr dc = N.GetDC(hwnd);
        IntPtr rc = N.wglCreateContext(dc);
        Renderer r = null;
        N.timeBeginPeriod(1);
        try
        {
            if (rc == IntPtr.Zero || !N.wglMakeCurrent(dc, rc)) throw new Exception("OpenGL コンテキストを作れない");
            GL.Load();
            unsafe { if (GL.SwapIntervalEXT != null) GL.SwapIntervalEXT(1); }
            Log.Write($"GL: {GL.Str(GL.RENDERER)} / {GL.Str(GL.VERSION)}");
            r = new Renderer();
            r.Init();

            var sw = Stopwatch.StartNew();
            double last = 0, monCheck = -10;
            Mon[] mons = Array.Empty<Mon>();
            uint myPid = (uint)Environment.ProcessId;
            int wPixVer = -1, wAnyVer = -1;

            while (!stopFlag)
            {
                double frameStart = sw.Elapsed.TotalSeconds;
                double dt = Math.Min(frameStart - last, 0.1);
                last = frameStart;

                // 止めている間も、ウィジェットが変わったら1枚だけ描き直す
                bool paused = S.Paused || N.IsIconic(hwnd);
                bool widgetChanged = Wallpaper && Widget != null && Widget.AnyVersion != wAnyVer;
                if (paused && !widgetChanged) { Thread.Sleep(50); continue; }
                if (paused) dt = 0;

                if (frameStart - monCheck > 1.0)
                {
                    monCheck = frameStart;
                    mons = Screen.AllScreens.Select(s => new Mon { Bounds = s.Bounds, Work = s.WorkingArea, Dpi = DpiScale(s.Bounds) }).ToArray();
                    if (Wallpaper && S.PauseWhenCovered) MarkCovered(mons, myPid);
                }
                if (Wallpaper && mons.Length > 0 && mons.All(m => m.Covered)) { Thread.Sleep(250); continue; }

                StepScene(dt);
                var fr = new Renderer.Frame
                {
                    SceneA = curScene,
                    SceneB = nextScene < 0 ? curScene : nextScene,
                    Mix = nextScene < 0 ? 0f : (float)(mixT * mixT * (3 - 2 * mixT)),
                    Time = (float)(sceneTime % 7200.0),
                    Exposure = 2.4f,
                    Glow = 0.10f,
                    Mono = S.Mono,
                };

                N.GetClientRect(hwnd, out var cr);
                if (Wallpaper)
                {
                    var o = new N.POINT();
                    N.ClientToScreen(hwnd, ref o);
                    for (int i = 0; i < mons.Length; i++)
                    {
                        if (mons[i].Covered) continue;
                        var b = mons[i].Bounds;
                        int x = b.X - o.X, yTop = b.Y - o.Y;
                        fr.Pitch = S.Pitch * mons[i].Dpi;
                        r.Render(x, cr.H - yTop - b.Height, b.Width, b.Height, i, fr, 0);
                    }
                    if (Widget != null)
                    {
                        wAnyVer = Widget.AnyVersion;
                        var wr = Widget.Get(ref wPixVer, out byte[] px, out int pw, out int ph);
                        if (px != null) r.UploadOverlay(px, pw, ph);
                        if (S.Widget && r.HasOverlay)
                            r.DrawOverlay(wr.X - o.X, cr.H - (wr.Y - o.Y) - wr.Height, wr.Width, wr.Height);
                    }
                }
                else
                {
                    float dpi = mons.Length > 0 ? mons[0].Dpi : 1f;
                    try { dpi = DpiScale(Screen.FromHandle(hwnd).Bounds); } catch { }
                    fr.Pitch = S.Pitch * dpi;
                    r.Render(0, 0, cr.W, cr.H, 0, fr, 0);
                }
                N.SwapBuffers(dc);

                double target = 1.0 / Math.Max(10, S.Fps);
                double spent = sw.Elapsed.TotalSeconds - frameStart;
                if (spent < target) Thread.Sleep((int)((target - spent) * 1000));
            }
        }
        catch (Exception ex)
        {
            Log.Write("描画スレッドで例外: " + ex);
            LastError = ex.Message;
        }
        finally
        {
            r?.Dispose();
            N.wglMakeCurrent(IntPtr.Zero, IntPtr.Zero);
            if (rc != IntPtr.Zero) N.wglDeleteContext(rc);
            N.ReleaseDC(hwnd, dc);
            N.timeEndPeriod(1);
        }
    }

    void StepScene(double dt)
    {
        sceneTime += dt * S.Speed;
        int want = S.Scene;
        if (want < 0)
        {
            cycleClock += dt;
            if (curScene < 0) want = 0;
            else
            {
                want = nextScene >= 0 ? nextScene : curScene;
                if (cycleClock > S.CycleMinutes * 60 || forceNext == 1)
                {
                    cycleClock = 0;
                    want = ((nextScene >= 0 ? nextScene : curScene) + 1) % Settings.SceneNames.Length;
                }
            }
        }
        else if (forceNext == 1) { /* 固定モードでは無視 */ }
        forceNext = 0;
        want = Math.Clamp(want, 0, Settings.SceneNames.Length - 1);

        if (curScene < 0) { curScene = want; return; }
        if (nextScene < 0 && want != curScene) { nextScene = want; mixT = 0; }
        if (nextScene >= 0)
        {
            mixT += dt / 3.0;
            if (mixT >= 1) { curScene = nextScene; nextScene = -1; mixT = 0; }
        }
    }

    /// <summary>最大化・全画面のウィンドウで隠れているモニターは描かない。</summary>
    static void MarkCovered(Mon[] mons, uint myPid)
    {
        var rects = new List<N.RECT>();
        N.EnumWindows((h, l) =>
        {
            if (!N.IsWindowVisible(h) || N.IsIconic(h)) return true;
            if (N.DwmGetWindowAttribute(h, 14, out int cloaked, 4) == 0 && cloaked != 0) return true;
            N.GetWindowThreadProcessId(h, out uint pid);
            if (pid == myPid) return true;
            string cls = N.ClassName(h);
            if (cls is "Progman" or "WorkerW" or "Shell_TrayWnd" or "Shell_SecondaryTrayWnd") return true;
            if ((N.ExStyle(h) & N.WS_EX_TOOLWINDOW) != 0) return true;
            if ((N.ExStyle(h) & N.WS_EX_TRANSPARENT) != 0) return true;
            N.GetWindowRect(h, out var rc);
            rects.Add(rc);
            return true;
        }, IntPtr.Zero);
        for (int i = 0; i < mons.Length; i++)
        {
            var w = mons[i].Work;
            mons[i].Covered = rects.Any(rc => rc.L <= w.Left + 2 && rc.T <= w.Top + 2 && rc.R >= w.Right - 2 && rc.B >= w.Bottom - 2);
        }
    }
}

static class Log
{
    static readonly object gate = new();
    public static string PathOf => System.IO.Path.Combine(AppContext.BaseDirectory, "dotscape.log");
    public static void Write(string s)
    {
        lock (gate)
        {
            try
            {
                var fi = new FileInfo(PathOf);
                if (fi.Exists && fi.Length > 512 * 1024) fi.Delete();
                File.AppendAllText(PathOf, $"{DateTime.Now:yyyy-MM-dd HH:mm:ss} {s}\n");
            }
            catch { }
        }
        try { Console.WriteLine(s); } catch { }
    }
}
