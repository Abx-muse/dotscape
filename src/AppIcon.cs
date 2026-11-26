using System.Drawing.Drawing2D;
using System.Drawing.Imaging;

namespace Dotscape;

/// <summary>アイコンをコードで描く（夕日と光の道をドットで）。</summary>
static class AppIcon
{
    static Icon big, small;
    public static Icon Big => big ??= Make(32);
    public static Icon Small => small ??= Make(16);

    public static Bitmap Draw(int size)
    {
        var bmp = new Bitmap(size, size, PixelFormat.Format32bppArgb);
        using var g = Graphics.FromImage(bmp);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.Clear(Color.Transparent);
        float rr = size * 0.22f;
        using (var path = new GraphicsPath())
        {
            path.AddArc(0, 0, rr * 2, rr * 2, 180, 90);
            path.AddArc(size - rr * 2 - 1, 0, rr * 2, rr * 2, 270, 90);
            path.AddArc(size - rr * 2 - 1, size - rr * 2 - 1, rr * 2, rr * 2, 0, 90);
            path.AddArc(0, size - rr * 2 - 1, rr * 2, rr * 2, 90, 90);
            path.CloseFigure();
            using var bg = new SolidBrush(Color.FromArgb(255, 12, 13, 22));
            g.FillPath(bg, path);
        }
        int n = size >= 48 ? 9 : size >= 32 ? 6 : 4;
        float pitch = size / (float)(n + 0.5f);
        float hzn = 0.52f;
        for (int j = 0; j < n + 1; j++)
        {
            for (int i = 0; i < n + 1; i++)
            {
                float x = (i + 0.5f + (j % 2) * 0.5f) * pitch * 0.95f + pitch * 0.1f;
                float y = (j + 0.6f) * pitch * 0.9f;
                float u = x / size, v = y / size;
                if (u < 0.08f || u > 0.94f || v < 0.08f || v > 0.94f) continue;
                float b;
                Color c;
                if (v < hzn)
                {
                    float d = MathF.Sqrt((u - 0.5f) * (u - 0.5f) + (v - 0.44f) * (v - 0.44f));
                    b = MathF.Exp(-d / 0.16f) * 1.1f + 0.10f + (hzn - v) * 0.1f;
                    c = Color.FromArgb(255, 255, (int)(120 + 110 * Math.Min(1, b)), (int)(70 + 90 * Math.Min(1, b * 0.7f)));
                }
                else
                {
                    float col = MathF.Exp(-MathF.Pow((u - 0.5f) / (0.06f + (v - hzn) * 0.5f), 2));
                    b = col * 0.95f + 0.06f;
                    c = Color.FromArgb(255, 255, 170, 110);
                }
                float r = pitch * 0.46f * MathF.Sqrt(Math.Clamp(b, 0.03f, 1f));
                using var br = new SolidBrush(c);
                g.FillEllipse(br, x - r, y - r, r * 2, r * 2);
            }
        }
        return bmp;
    }

    static Icon Make(int size)
    {
        using var bmp = Draw(size);
        return Icon.FromHandle(bmp.GetHicon());
    }

    /// <summary>PNG を詰めた .ico を書く（exe のアイコン用）。</summary>
    public static void WriteIco(string path)
    {
        int[] sizes = { 16, 24, 32, 48, 64, 128, 256 };
        var pngs = sizes.Select(s =>
        {
            using var b = Draw(s);
            using var ms = new MemoryStream();
            b.Save(ms, ImageFormat.Png);
            return ms.ToArray();
        }).ToArray();
        using var fs = File.Create(path);
        using var w = new BinaryWriter(fs);
        w.Write((ushort)0); w.Write((ushort)1); w.Write((ushort)sizes.Length);
        int offset = 6 + 16 * sizes.Length;
        for (int i = 0; i < sizes.Length; i++)
        {
            w.Write((byte)(sizes[i] >= 256 ? 0 : sizes[i]));
            w.Write((byte)(sizes[i] >= 256 ? 0 : sizes[i]));
            w.Write((byte)0); w.Write((byte)0);
            w.Write((ushort)1); w.Write((ushort)32);
            w.Write(pngs[i].Length); w.Write(offset);
            offset += pngs[i].Length;
        }
        foreach (var p in pngs) w.Write(p);
    }
}
