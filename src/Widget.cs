using System.Globalization;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Drawing.Text;
using System.Runtime.InteropServices;

namespace Dotscape;

/// <summary>
/// 壁紙に描く小さな操作パネル（シーン・一時停止・ドットの細かさ）。アイコンの裏に置く。
/// 窓は作らず、絵を壁紙の描画スレッドに渡して GL で重ねる（25H2 の壁紙の層は子窓の透明が当てにならない）。
/// アイコン層の裏はクリックを受けられないので、WH_MOUSE_LL でクリックを拾う。
/// 「パネルの範囲」かつ「カーソルの下がデスクトップ」かつ「ホバー中のアイコンが無い」ときだけ操作にして、
/// そのクリックは飲み込む（アイコンと重なっているところはアイコンが勝つ）。
/// </summary>
sealed class Widget
{
    readonly Settings S;
    public event Action Changed;
    /// <summary>壁紙モードのときだけ true を返す（ウィンドウモードでデスクトップのクリックを奪わない）</summary>
    public Func<bool> Enabled = () => true;

    // 描画スレッドに渡すもの
    readonly object gate = new();
    byte[] pixels;
    int pw, ph;
    Rectangle rect;          // 画面座標
    int pixelVersion, anyVersion;

    float k = 1f;
    int hover = -1, pressed = -1;
    bool dragging;
    N.POINT dragCursor;
    Point dragStart;
    string sig = "";
    IntPtr hook;
    readonly System.Windows.Forms.Timer poll;

    const int BW = 368, BH = 86;
    const int RowTop = 28, RowBottom = 62;
    const int IdCycle = 30, IdPause = 31, IdPitch = 40;
    static readonly float[] Pitches = { 8f, 11f, 15f, 21f };
    static readonly string[] PitchNames = { "細かい", "ふつう", "粗い", "とても粗い" };
    static readonly float[] PitchX = { 286f, 303f, 322f, 344f };
    static readonly float[] PitchR = { 1.8f, 2.8f, 4.0f, 5.6f };

    static Widget current;
    static readonly HookProc hookProc = OnHook;

    public Widget(Settings s)
    {
        S = s;
        current = this;
        poll = new System.Windows.Forms.Timer { Interval = 400 };
        poll.Tick += (_, _) => { if (S.Widget && Sig() != sig) Render(); };
        poll.Start();
    }

    string Sig() => $"{S.Scene}|{S.Pitch}|{S.Paused}|{hover}|{pressed}";

    /// <summary>
    /// --widget-png 出力 倍率 シーン ドット間隔 停止(0/1) ホバー 押下
    /// 状態を指定してパネルだけを透明 PNG に描く（告知動画の合成用）。ホバー・押下の番号は
    /// シーン 0〜9、順番に流す 30、一時停止 31、ドットの細かさ 40〜43、なし -1。
    /// </summary>
    public static int SavePng(string[] a)
    {
        var inv = CultureInfo.InvariantCulture;
        var s = new Settings { Scene = int.Parse(a[3]), Pitch = float.Parse(a[4], inv), Paused = a[5] == "1" };
        var wd = new Widget(s) { k = float.Parse(a[2], inv), hover = int.Parse(a[6]), pressed = int.Parse(a[7]) };
        wd.poll.Stop();
        using var bmp = new Bitmap(wd.W, wd.H, PixelFormat.Format32bppArgb);
        using (var g = Graphics.FromImage(bmp))
        {
            g.Clear(Color.Transparent);
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.PixelOffsetMode = PixelOffsetMode.HighQuality;
            g.TextRenderingHint = TextRenderingHint.AntiAliasGridFit;
            g.ScaleTransform(wd.k, wd.k);
            wd.Draw(g);
        }
        bmp.Save(a[1], ImageFormat.Png);
        return 0;
    }

    // ---------------- 描画スレッドから読む ----------------

    public int AnyVersion { get { lock (gate) return anyVersion; } }

    /// <summary>今の位置（画面座標）と、絵が新しければその画素（BGRA・乗算済み・上から下）。</summary>
    public Rectangle Get(ref int lastPixelVersion, out byte[] px, out int w, out int h)
    {
        lock (gate)
        {
            px = null; w = pw; h = ph;
            if (pixelVersion != lastPixelVersion) { px = pixels; lastPixelVersion = pixelVersion; }
            return rect;
        }
    }

    // ---------------- 出す・消す ----------------

    public void Show()
    {
        var p = ScreenPos();
        k = DpiAt(p.X + 20, p.Y + 20);
        // 画面からはみ出さないように寄せる（大きさが変わったときのため）
        var wa = Screen.FromPoint(new Point(p.X + 20, p.Y + 20)).WorkingArea;
        p.X = Math.Clamp(p.X, wa.Left, Math.Max(wa.Left, wa.Right - W));
        p.Y = Math.Clamp(p.Y, wa.Top, Math.Max(wa.Top, wa.Bottom - H));
        lock (gate) { rect = new Rectangle(p.X, p.Y, W, H); anyVersion++; }
        Render();
        if (hook == IntPtr.Zero)
        {
            hook = SetWindowsHookExW(14 /* WH_MOUSE_LL */, hookProc, N.GetModuleHandleW(null), 0);
            if (hook == IntPtr.Zero) Log.Write("ウィジェット: マウスフックを付けられない " + Marshal.GetLastWin32Error());
        }
        Log.Write($"ウィジェット: at=({p.X},{p.Y}) scale={k} hook={(hook != IntPtr.Zero)}");
    }

    public void Hide()
    {
        if (hook != IntPtr.Zero) { UnhookWindowsHookEx(hook); hook = IntPtr.Zero; }
        hover = pressed = -1;
        dragging = false;
        lock (gate) anyVersion++;
    }

    int W => (int)MathF.Round(BW * k);
    int H => (int)MathF.Round(BH * k);

    N.POINT ScreenPos()
    {
        int x = S.WidgetX, y = S.WidgetY;
        bool onScreen = x != int.MinValue && Screen.AllScreens.Any(s => s.WorkingArea.Contains(x + 20, y + 20));
        if (!onScreen)
        {
            var wa = Screen.PrimaryScreen.WorkingArea;
            float kk = DpiAt(wa.X + wa.Width / 2, wa.Y + wa.Height / 2);
            x = (int)(wa.Right - (BW + 28) * kk);
            y = (int)(wa.Bottom - (BH + 28) * kk);
        }
        return new N.POINT { X = x, Y = y };
    }

    static float DpiAt(int x, int y)
    {
        try
        {
            IntPtr m = MonitorFromPoint(new System.Drawing.Point(x, y), 2);
            if (GetDpiForMonitor(m, 0, out uint dx, out _) == 0) return dx / 96f;
        }
        catch { }
        return 1f;
    }

    // ---------------- 描く ----------------

    void Render()
    {
        sig = Sig();
        int w = W, h = H;
        using var bmp = new Bitmap(w, h, PixelFormat.Format32bppPArgb);
        using (var g = Graphics.FromImage(bmp))
        {
            g.Clear(Color.Transparent);
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.PixelOffsetMode = PixelOffsetMode.HighQuality;
            g.TextRenderingHint = TextRenderingHint.AntiAliasGridFit;
            g.ScaleTransform(k, k);
            Draw(g);
        }
        var data = bmp.LockBits(new Rectangle(0, 0, w, h), ImageLockMode.ReadOnly, PixelFormat.Format32bppPArgb);
        var px = new byte[w * h * 4];
        for (int y = 0; y < h; y++) Marshal.Copy(data.Scan0 + y * data.Stride, px, y * w * 4, w * 4);
        bmp.UnlockBits(data);
        lock (gate)
        {
            pixels = px; pw = w; ph = h;
            rect = new Rectangle(rect.X, rect.Y, w, h);
            pixelVersion++; anyVersion++;
        }
    }

    static GraphicsPath RoundRect(float x, float y, float w, float h, float r)
    {
        var p = new GraphicsPath();
        float d = r * 2;
        p.AddArc(x, y, d, d, 180, 90);
        p.AddArc(x + w - d, y, d, d, 270, 90);
        p.AddArc(x + w - d, y + h - d, d, d, 0, 90);
        p.AddArc(x, y + h - d, d, d, 90, 90);
        p.CloseFigure();
        return p;
    }

    static float SceneX(int i) => 24 + 32 * i;

    void Draw(Graphics g)
    {
        using (var panel = RoundRect(0.5f, 0.5f, BW - 1, BH - 1, 18))
        {
            using (var b = new SolidBrush(Color.FromArgb(200, 10, 10, 16))) g.FillPath(b, panel);
            using (var p = new Pen(Color.FromArgb(30, 255, 255, 255), 1f)) g.DrawPath(p, panel);
        }

        // 上の段：シーン（それぞれの景色をドットで縮めた丸）と「順番に流す」
        int n = Settings.SceneNames.Length;
        for (int i = 0; i <= n; i++)
        {
            float cx = SceneX(i), cy = RowTop;
            if (i < n) DrawSceneIcon(g, i, cx, cy, 11f);
            else DrawCycleIcon(g, cx, cy, 11f);
            int id = i < n ? i : IdCycle;
            bool active = i < n ? S.Scene == i : S.Scene < 0;
            if (active || hover == id)
            {
                using var ring = new Pen(Color.FromArgb(active ? 225 : 95, 255, 255, 255), active ? 1.6f : 1.2f);
                g.DrawEllipse(ring, cx - 14, cy - 14, 28, 28);
            }
        }

        // 下の段：一時停止、ラベル、ドットの細かさ
        {
            float cx = 24, cy = RowBottom;
            int a = pressed == IdPause ? 60 : hover == IdPause ? 42 : 22;
            using (var b = new SolidBrush(Color.FromArgb(a, 255, 255, 255))) g.FillEllipse(b, cx - 12, cy - 12, 24, 24);
            using var ib = new SolidBrush(Color.FromArgb(230, 245, 245, 250));
            if (S.Paused)
                g.FillPolygon(ib, new[] { new PointF(cx - 3.2f, cy - 5.2f), new PointF(cx - 3.2f, cy + 5.2f), new PointF(cx + 5.4f, cy) });
            else
            {
                g.FillRectangle(ib, cx - 4.4f, cy - 5f, 3f, 10f);
                g.FillRectangle(ib, cx + 1.4f, cy - 5f, 3f, 10f);
            }
        }

        string label = Label();
        using (var f = new Font("Yu Gothic UI", 12f, FontStyle.Regular, GraphicsUnit.Pixel))
        using (var tb = new SolidBrush(Color.FromArgb(215, 236, 236, 242)))
        using (var sf = new StringFormat { LineAlignment = StringAlignment.Center, Trimming = StringTrimming.EllipsisCharacter, FormatFlags = StringFormatFlags.NoWrap })
            g.DrawString(label, f, tb, new RectangleF(44, RowBottom - 12, 222, 24), sf);

        for (int i = 0; i < Pitches.Length; i++)
        {
            bool active = Math.Abs(S.Pitch - Pitches[i]) < 0.1f;
            int id = IdPitch + i;
            int a = active ? 240 : hover == id ? 170 : 85;
            using var b = new SolidBrush(Color.FromArgb(a, 240, 240, 246));
            float r = PitchR[i];
            g.FillEllipse(b, PitchX[i] - r, RowBottom - r, r * 2, r * 2);
        }
    }

    string Label()
    {
        int n = Settings.SceneNames.Length;
        if (hover >= 0 && hover < n) return Settings.SceneNames[hover];
        if (hover == IdCycle) return $"順番に流す（{S.CycleMinutes}分ごと）";
        if (hover == IdPause) return S.Paused ? "再生する" : "一時停止";
        if (hover >= IdPitch) return "ドット：" + PitchNames[hover - IdPitch];
        string scene = S.Scene < 0 ? "順番に流す" : Settings.SceneNames[Math.Clamp(S.Scene, 0, n - 1)];
        return S.Paused ? scene + "（停止中）" : scene;
    }

    static void DrawCycleIcon(Graphics g, float cx, float cy, float R)
    {
        using (var b = new SolidBrush(Color.FromArgb(255, 22, 22, 30))) g.FillEllipse(b, cx - R, cy - R, R * 2, R * 2);
        // 3つの景色の色のドットが輪になって回る
        Color[] cs = { Color.FromArgb(255, 170, 96), Color.FromArgb(120, 160, 255), Color.FromArgb(110, 235, 190), Color.FromArgb(255, 110, 150), Color.FromArgb(255, 210, 160) };
        for (int i = 0; i < 10; i++)
        {
            float a = (float)(i / 10.0 * Math.PI * 2 - Math.PI / 2);
            float rr = 0.6f + 1.4f * (i / 9f);
            float x = cx + MathF.Cos(a) * R * 0.58f, y = cy + MathF.Sin(a) * R * 0.58f;
            using var b = new SolidBrush(cs[i % cs.Length]);
            g.FillEllipse(b, x - rr, y - rr, rr * 2, rr * 2);
        }
    }

    /// <summary>シーンの景色を、明るさ＝ドットの大きさで小さな丸に描く。</summary>
    static void DrawSceneIcon(Graphics g, int scene, float cx, float cy, float R)
    {
        using var clip = new GraphicsPath();
        clip.AddEllipse(cx - R, cy - R, R * 2, R * 2);
        using (var b = new SolidBrush(Color.FromArgb(255, 20, 20, 28))) g.FillPath(b, clip);
        var saved = g.Clip;
        g.SetClip(clip);
        float p = R * 0.36f;
        float rowH = p * 0.866f;
        for (int j = -4; j <= 4; j++)
        {
            float y = cy + j * rowH;
            float ox = (j & 1) != 0 ? p * 0.5f : 0f;
            for (int i = -4; i <= 4; i++)
            {
                float x = cx + i * p + ox;
                float u = (x - cx) / R, v = (y - cy) / R;
                if (u * u + v * v > 1.1f) continue;
                var (lum, c) = Sample(scene, u, v, i, j);
                lum = Math.Clamp(lum, 0f, 1f);
                float rr = p * (0.10f + 0.40f * MathF.Sqrt(lum));
                using var b = new SolidBrush(c);
                g.FillEllipse(b, x - rr, y - rr, rr * 2, rr * 2);
            }
        }
        g.Clip = saved;
    }

    static float G(float x, float w) => MathF.Exp(-(x * x) / (w * w));
    static float Hash(int i, int j) { uint h = (uint)(i * 374761393 + j * 668265263); h = (h ^ (h >> 13)) * 1274126177; return (h & 0xFFFF) / 65535f; }

    static (float, Color) Sample(int scene, float u, float v, int i, int j)
    {
        switch (scene)
        {
            case 0: // 夜の高速：左に白い前照灯、右に赤い尾灯
            {
                float band = G(v - 0.30f, 0.20f) * (0.35f + 0.65f * G(u, 0.7f));
                return (0.05f + band, u < 0 ? Color.FromArgb(255, 236, 214) : Color.FromArgb(255, 84, 60));
            }
            case 1: // 夕暮れの高速
            {
                if (v < 0.25f) return (0.12f + 0.8f * G(v - 0.15f, 0.40f), Color.FromArgb(255, 150, 96));
                return (0.06f + 0.55f * G(v - 0.55f, 0.12f), Color.FromArgb(255, 205, 160));
            }
            case 2: // 夕方の海
            {
                float sun = MathF.Sqrt(u * u + (v + 0.20f) * (v + 0.20f)) < 0.32f ? 1f : 0f;
                if (v < 0.10f) return (Math.Max(0.22f + 0.25f * (v + 1f), sun), Color.FromArgb(255, 160, 92));
                return (0.06f + 0.75f * G(u, 0.16f) * G(v - 0.35f, 0.5f), Color.FromArgb(255, 128, 92));
            }
            case 3: // 夜の海
            {
                float moon = MathF.Sqrt((u - 0.35f) * (u - 0.35f) + (v + 0.40f) * (v + 0.40f)) < 0.24f ? 1f : 0f;
                if (v < 0.15f) return (Math.Max(0.06f, moon), moon > 0 ? Color.FromArgb(225, 232, 255) : Color.FromArgb(110, 140, 220));
                return (0.06f + 0.6f * G(u - 0.35f, 0.18f) * (Hash(i, j) > 0.3f ? 1f : 0.3f), Color.FromArgb(170, 195, 255));
            }
            case 4: // トンネル：オレンジの灯りの輪
            {
                float r = MathF.Sqrt(u * u + v * v);
                return (0.04f + 0.95f * G(r - 0.72f, 0.16f) * (v < 0.3f ? 1f : 0.35f), Color.FromArgb(255, 160, 72));
            }
            case 5: // 夜の電車：横に並ぶビルの窓
            {
                bool band = v > -0.35f && v < 0.35f;
                float h = Hash(i, j);
                if (band && h > 0.45f) return (0.75f, h > 0.82f ? Color.FromArgb(205, 225, 255) : Color.FromArgb(255, 190, 120));
                return (v > 0.45f ? 0.12f : 0.05f, Color.FromArgb(200, 140, 170));
            }
            case 7: // 夜のガソリンスタンド：蛍光灯の屋根と赤い帯
            {
                if (v > -0.45f && v < -0.25f && MathF.Abs(u) < 0.8f) return (0.7f, Color.FromArgb(255, 80, 70));
                if (v > -0.25f && v < -0.05f && MathF.Abs(u) < 0.8f) return (0.95f, Color.FromArgb(200, 255, 240));
                if (v > 0.2f) return (0.10f + 0.35f * G(u, 0.6f) * G(v - 0.45f, 0.25f), Color.FromArgb(170, 230, 215));
                return (0.05f, Color.FromArgb(90, 130, 140));
            }
            case 8: // 真上から見た高速：斜めの道に白と赤の灯り
            {
                float d = (u * 0.9f - v * 0.45f);
                if (MathF.Abs(d) < 0.30f) { float h = Hash(i, j); return (h > 0.6f ? 0.9f : 0.22f, h > 0.8f ? Color.FromArgb(255, 70, 50) : Color.FromArgb(255, 235, 210)); }
                return (Hash(i, j) > 0.85f ? 0.35f : 0.05f, Color.FromArgb(255, 170, 100));
            }
            case 9: // ネオンの街：赤い空とビルの影
            {
                float top = 0.05f + 0.35f * Hash(i, 3);
                if (v > top) { float h = Hash(i, j); return (h > 0.6f ? 0.75f : 0.06f, h > 0.85f ? Color.FromArgb(90, 240, 255) : h > 0.75f ? Color.FromArgb(255, 60, 150) : Color.FromArgb(255, 180, 120)); }
                return (0.30f + 0.3f * (v + 1f) * 0.5f, Color.FromArgb(230, 60, 110));
            }
            case 6:
            default: // 雨の窓：にじんだ街の灯り
            {
                float a = G(MathF.Sqrt((u + 0.35f) * (u + 0.35f) + (v - 0.2f) * (v - 0.2f)), 0.32f);
                float b = G(MathF.Sqrt((u - 0.35f) * (u - 0.35f) + (v + 0.15f) * (v + 0.15f)), 0.28f);
                float c = G(MathF.Sqrt((u - 0.1f) * (u - 0.1f) + (v - 0.55f) * (v - 0.55f)), 0.25f);
                float m = Math.Max(a, Math.Max(b, c));
                Color col = m == a ? Color.FromArgb(255, 165, 95) : m == b ? Color.FromArgb(100, 235, 185) : Color.FromArgb(255, 110, 160);
                return (0.05f + 0.85f * m, col);
            }
        }
    }

    // ---------------- 操作 ----------------

    int HitAt(float x, float y)
    {
        int n = Settings.SceneNames.Length;
        if (MathF.Abs(y - RowTop) < 15)
        {
            for (int i = 0; i < n; i++) if (MathF.Abs(x - SceneX(i)) < 15) return i;
            if (MathF.Abs(x - SceneX(n)) < 15) return IdCycle;
        }
        if (MathF.Abs(y - RowBottom) < 14)
        {
            if (MathF.Abs(x - 24) < 14) return IdPause;
            for (int i = 0; i < Pitches.Length; i++) if (MathF.Abs(x - PitchX[i]) < 9) return IdPitch + i;
        }
        return -1;
    }

    void Activate(int id)
    {
        if (id >= 0 && id < Settings.SceneNames.Length) S.Scene = id;
        else if (id == IdCycle) S.Scene = -1;
        else if (id == IdPause) S.Paused = !S.Paused;
        else if (id >= IdPitch) S.Pitch = Pitches[id - IdPitch];
        else return;
        S.Save();
        Changed?.Invoke();
    }

    void SavePos()
    {
        Rectangle r;
        lock (gate) r = rect;
        S.WidgetX = r.X;
        S.WidgetY = r.Y;
        S.Save();
        float nk = DpiAt(r.X + 20, r.Y + 20);
        if (MathF.Abs(nk - k) > 0.01f) k = nk; // 別の DPI のモニターへ移ったら大きさを描き直す
    }

    /// <summary>カーソルの下がデスクトップ（アイコン層）ならその窓。ほかのアプリの窓の上なら 0。</summary>
    static IntPtr DesktopListAt(N.POINT pt)
    {
        IntPtr h = WindowFromPoint(pt);
        for (IntPtr w = h; w != IntPtr.Zero; w = N.GetParent(w))
        {
            string c = N.ClassName(w);
            if (c == "SHELLDLL_DefView" || c == "Progman" || c == "WorkerW") return h;
        }
        return IntPtr.Zero;
    }

    /// <summary>その場所にアイコンがあるか。デスクトップはホバー中のアイコンを覚えているので、それを聞く。</summary>
    static bool IconHot(IntPtr list)
    {
        if (N.ClassName(list) != "SysListView32") return false;
        N.SendMessageTimeoutW(list, 0x103D /* LVM_GETHOTITEM */, IntPtr.Zero, IntPtr.Zero, 2 /* SMTO_ABORTIFHUNG */, 50, out IntPtr res);
        return (int)(long)res >= 0;
    }

    /// <returns>true ならこのマウス操作を飲み込む</returns>
    bool OnMouse(int msg, N.POINT pt)
    {
        if (!S.Widget || !Enabled()) return false;
        Rectangle r;
        lock (gate) r = rect;

        if (dragging)
        {
            if (msg == 0x200)
            {
                lock (gate) { rect = new Rectangle(dragStart.X + pt.X - dragCursor.X, dragStart.Y + pt.Y - dragCursor.Y, r.Width, r.Height); anyVersion++; }
                return false;
            }
            if (msg == 0x202) { dragging = false; SavePos(); Render(); return true; }
            return false;
        }
        if (pressed >= 0)
        {
            if (msg != 0x202) return false;
            int was = pressed;
            pressed = -1;
            if (r.Contains(pt.X, pt.Y) && HitAt((pt.X - r.X) / k, (pt.Y - r.Y) / k) == was) Activate(was);
            Render();
            return true;
        }

        bool inside = r.Contains(pt.X, pt.Y);
        IntPtr list = inside ? DesktopListAt(pt) : IntPtr.Zero;
        if (list == IntPtr.Zero) inside = false;
        float x = (pt.X - r.X) / k, y = (pt.Y - r.Y) / k;
        if (msg == 0x200)
        {
            int hv = inside && !IconHot(list) ? HitAt(x, y) : -1; // アイコンの上ではパネルは反応しない（押すときと同じくアイコンが勝つ）
            if (hv != hover) { hover = hv; Render(); }
            return false;
        }
        if (msg == 0x201 && inside)
        {
            if (IconHot(list)) return false; // アイコンを押した
            int id = HitAt(x, y);
            if (id >= 0) { pressed = id; Render(); }
            else { dragging = true; dragCursor = pt; dragStart = r.Location; }
            return true;
        }
        return false;
    }

    static IntPtr OnHook(int code, IntPtr wParam, IntPtr lParam)
    {
        if (code >= 0 && current != null)
        {
            try
            {
                var ms = Marshal.PtrToStructure<MSLLHOOKSTRUCT>(lParam);
                if (current.OnMouse((int)(long)wParam, ms.pt)) return (IntPtr)1;
            }
            catch (Exception ex) { Log.Write("ウィジェット: " + ex.Message); }
        }
        return CallNextHookEx(IntPtr.Zero, code, wParam, lParam);
    }

    // ---------------- Win32 ----------------

    delegate IntPtr HookProc(int code, IntPtr w, IntPtr l);
    [StructLayout(LayoutKind.Sequential)] struct MSLLHOOKSTRUCT { public N.POINT pt; public uint mouseData, flags, time; public IntPtr extra; }

    [DllImport("user32.dll", SetLastError = true)] static extern IntPtr SetWindowsHookExW(int id, HookProc proc, IntPtr mod, uint thread);
    [DllImport("user32.dll")] static extern bool UnhookWindowsHookEx(IntPtr h);
    [DllImport("user32.dll")] static extern IntPtr CallNextHookEx(IntPtr h, int code, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(N.POINT pt);
    [DllImport("user32.dll")] static extern IntPtr MonitorFromPoint(System.Drawing.Point pt, uint flags);
    [DllImport("shcore.dll")] static extern int GetDpiForMonitor(IntPtr mon, int type, out uint x, out uint y);
}
