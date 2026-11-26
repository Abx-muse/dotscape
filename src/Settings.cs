using System.Text.Json;

namespace Dotscape;

public sealed class Settings
{
    public static readonly string[] SceneNames = { "夜の高速", "夕暮れの高速", "夕方の海", "夜の海", "トンネル", "夜の電車", "雨の窓", "夜のガソリンスタンド", "真上から見た高速", "ネオンの街" };

    /// <summary>0 以上 = そのシーンに固定、-1 = 順番に流す</summary>
    public int Scene { get; set; } = 0;
    public int CycleMinutes { get; set; } = 10;
    /// <summary>ドット間隔（96dpi 換算の px）</summary>
    public float Pitch { get; set; } = 11f;
    public int Fps { get; set; } = 60;
    public float Speed { get; set; } = 1f;
    public bool Mono { get; set; } = false;
    public bool Paused { get; set; } = false;
    public bool WindowMode { get; set; } = false;
    public bool PauseWhenCovered { get; set; } = true;
    public bool Widget { get; set; } = true;
    /// <summary>ウィジェットの左上（画面座標）。int.MinValue なら右下に置く</summary>
    public int WidgetX { get; set; } = int.MinValue;
    public int WidgetY { get; set; } = int.MinValue;

    static string PathOf => System.IO.Path.Combine(AppContext.BaseDirectory, "dotscape-settings.json");

    public static Settings Load()
    {
        try
        {
            if (File.Exists(PathOf)) return JsonSerializer.Deserialize<Settings>(File.ReadAllText(PathOf)) ?? new Settings();
        }
        catch { }
        return new Settings();
    }

    public void Save()
    {
        try { File.WriteAllText(PathOf, JsonSerializer.Serialize(this, new JsonSerializerOptions { WriteIndented = true })); }
        catch { }
    }
}
