using Microsoft.Win32;

namespace Dotscape;

/// <summary>タスクトレイに常駐して、壁紙モード／ウィンドウモードを切り替える。</summary>
sealed class TrayApp : ApplicationContext
{
    readonly Settings S;
    readonly Engine eng;
    readonly Widget widget;
    readonly NotifyIcon tray;
    readonly System.Windows.Forms.Timer watchdog;
    readonly SynchronizationContext ui;
    ContextMenuStrip menu;
    const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";

    public TrayApp(string[] args)
    {
        S = Settings.Load();
        if (args.Contains("--window")) S.WindowMode = true;
        if (args.Contains("--wallpaper")) S.WindowMode = false;
        eng = new Engine(S);
        widget = new Widget(S);
        eng.Widget = widget;
        widget.Enabled = () => eng.Wallpaper && eng.Hwnd != IntPtr.Zero;

        menu = new ContextMenuStrip();
        menu.Opening += (s, e) => BuildMenu();
        BuildMenu();
        tray = new NotifyIcon { Icon = AppIcon.Small, Text = "Dotscape", Visible = true, ContextMenuStrip = menu };
        tray.DoubleClick += (s, e) => SetMode(!eng.Wallpaper ? true : false);
        ui = SynchronizationContext.Current ?? new WindowsFormsSynchronizationContext();

        GlWindow.CloseRequested += h => { if (h == eng.Hwnd) SetMode(true); };
        GlWindow.DoubleClick += h => { if (h == eng.Hwnd) eng.ToggleFullscreen(); };
        GlWindow.KeyDown += OnKey;
        SystemEvents.DisplaySettingsChanged += (s, e) => ui.Post(_ => { Restart(); if (S.Widget) widget.Show(); }, null);

        watchdog = new System.Windows.Forms.Timer { Interval = 3000 };
        watchdog.Tick += (s, e) =>
        {
            if (eng.Wallpaper && eng.Hwnd != IntPtr.Zero && !Desktop.StillEmbedded(eng.Hwnd))
            {
                Log.Write("壁紙の親が変わったので貼り直す");
                Restart();
            }
        };
        watchdog.Start();

        Restart();
        if (S.Widget) widget.Show();
    }

    void Restart()
    {
        bool wantWallpaper = !S.WindowMode;
        if (!eng.Start(wantWallpaper) && wantWallpaper)
        {
            Log.Write("壁紙に貼れなかった: " + eng.LastError);
            tray.ShowBalloonTip(4000, "Dotscape", "壁紙の層に貼れなかったので、ウィンドウで表示します。", ToolTipIcon.Warning);
            S.WindowMode = true;
            eng.Start(false);
        }
    }

    void SetMode(bool wallpaper)
    {
        S.WindowMode = !wallpaper;
        S.Save();
        Restart();
    }

    void OnKey(IntPtr h, int vk)
    {
        if (h != eng.Hwnd) return;
        switch (vk)
        {
            case 0x7A: eng.ToggleFullscreen(); break;                     // F11
            case 0x1B: if (eng.Fullscreen) eng.ToggleFullscreen(); break; // Esc
            case 0x27: SetScene(((S.Scene < 0 ? 0 : S.Scene) + 1) % Settings.SceneNames.Length); break; // →
            case 0x25: SetScene(((S.Scene < 0 ? 0 : S.Scene) + Settings.SceneNames.Length - 1) % Settings.SceneNames.Length); break; // ←
            case 0x20: S.Paused = !S.Paused; S.Save(); break;             // Space
        }
    }

    void SetScene(int i) { S.Scene = i; S.Save(); }

    ToolStripMenuItem Item(string text, bool check, Action act)
    {
        var it = new ToolStripMenuItem(text) { Checked = check };
        it.Click += (s, e) => { act(); S.Save(); };
        return it;
    }

    void BuildMenu()
    {
        menu.Items.Clear();
        var head = new ToolStripMenuItem("Dotscape") { Enabled = false };
        menu.Items.Add(head);
        menu.Items.Add(new ToolStripSeparator());
        for (int i = 0; i < Settings.SceneNames.Length; i++)
        {
            int k = i;
            menu.Items.Add(Item(Settings.SceneNames[i], S.Scene == i, () => S.Scene = k));
        }
        menu.Items.Add(Item($"順番に流す（{S.CycleMinutes}分ごと）", S.Scene < 0, () => S.Scene = -1));
        menu.Items.Add(new ToolStripSeparator());

        var dots = new ToolStripMenuItem("ドットの細かさ");
        foreach (var (name, v) in new[] { ("細かい", 8f), ("ふつう", 11f), ("粗い", 15f), ("とても粗い", 21f) })
            dots.DropDownItems.Add(Item(name, Math.Abs(S.Pitch - v) < 0.1f, () => S.Pitch = v));
        menu.Items.Add(dots);

        var speed = new ToolStripMenuItem("動きの速さ");
        foreach (var (name, v) in new[] { ("ゆっくり", 0.6f), ("ふつう", 1f), ("はやめ", 1.5f) })
            speed.DropDownItems.Add(Item(name, Math.Abs(S.Speed - v) < 0.01f, () => S.Speed = v));
        menu.Items.Add(speed);

        var fps = new ToolStripMenuItem("なめらかさ");
        fps.DropDownItems.Add(Item("60fps", S.Fps >= 60, () => S.Fps = 60));
        fps.DropDownItems.Add(Item("30fps（省エネ）", S.Fps < 60, () => S.Fps = 30));
        menu.Items.Add(fps);

        menu.Items.Add(Item("単色", S.Mono, () => S.Mono = !S.Mono));
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add(Item("壁紙にする", !S.WindowMode, () => SetMode(true)));
        menu.Items.Add(Item("ウィンドウで見る", S.WindowMode, () => SetMode(false)));
        menu.Items.Add(Item("一時停止", S.Paused, () => S.Paused = !S.Paused));
        menu.Items.Add(Item("ウィジェットを出す", S.Widget, ToggleWidget));
        menu.Items.Add(Item("ほかのアプリで隠れたら止める", S.PauseWhenCovered, () => S.PauseWhenCovered = !S.PauseWhenCovered));
        menu.Items.Add(Item("Windows の起動時に始める", IsStartup(), ToggleStartup));
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add(Item("終了", false, Quit));
    }

    static bool IsStartup()
    {
        using var k = Registry.CurrentUser.OpenSubKey(RunKey);
        return k?.GetValue("Dotscape") is string;
    }

    static void ToggleStartup()
    {
        using var k = Registry.CurrentUser.CreateSubKey(RunKey);
        if (k.GetValue("Dotscape") is string) k.DeleteValue("Dotscape");
        else k.SetValue("Dotscape", $"\"{Environment.ProcessPath}\" --wallpaper");
    }

    void ToggleWidget()
    {
        S.Widget = !S.Widget;
        if (S.Widget) widget.Show(); else widget.Hide();
    }

    void Quit()
    {
        watchdog.Stop();
        widget.Hide();
        S.Save();
        eng.Stop();
        tray.Visible = false;
        tray.Dispose();
        ExitThread();
    }
}
