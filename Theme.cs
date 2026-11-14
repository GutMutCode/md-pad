using System.IO;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Windows.Media;

namespace MdPad;

// 색 테마. spec/themes/*.json을 두 앱이 함께 읽는다. 이 앱은 실행 파일에 넣어 둔다(EmbeddedResource).
// 색은 #RRGGBB이거나 투명도를 붙인 #RRGGBBAA다.
sealed record Theme(string Id, string Name, string Appearance, [property: JsonPropertyName("colors")] Dictionary<string, string> Palette)
{
    // 모든 테마가 갖는 색의 이름.
    public static readonly string[] Keys =
    [
        "background", "foreground", "muted", "border", "panel", "selection", "cursor", "search", "searchCurrent",
        "heading1", "heading2", "heading3", "heading4", "heading5", "heading6",
        "strong", "emphasis", "code", "codeBackground", "link", "url", "marker", "quote",
    ];

    // 고르는 목록의 차례. 없는 테마는 뒤에 이름 차례로 둔다.
    static readonly string[] Order =
    [
        "default", "tokyonight-night", "tokyonight-storm", "tokyonight-moon", "tokyonight-day",
        "catppuccin-latte", "catppuccin-frappe", "catppuccin-macchiato", "catppuccin-mocha",
    ];

    public const string DefaultId = "default";

    // 시스템 따라가기: 밝으면 Latte, 어두우면 Mocha를 쓴다.
    public const string SystemId = "system";
    public const string SystemLight = "catppuccin-latte";
    public const string SystemDark = "catppuccin-mocha";

    static readonly JsonSerializerOptions Options = new() { PropertyNameCaseInsensitive = true };

    public bool IsDark => Appearance == "dark";

    public Color Color(string key) => Palette.TryGetValue(key, out var hex) && Parse(hex) is { } color ? color : Colors.Magenta;

    public SolidColorBrush Brush(string key, byte? alpha = null)
    {
        var color = Color(key);
        if (alpha is { } a) color.A = a;
        var brush = new SolidColorBrush(color);
        brush.Freeze();
        return brush;
    }

    // 아이콘처럼 "파란색", "노란색"이 필요한 곳의 색 이름과 색상각. 테마의 색 이름은 뜻으로 붙어 있어서
    // heading1이 어떤 테마에서는 파랑이고 어떤 테마에서는 빨강이므로, 색상각이 가장 가까운 테마 색을 고른다.
    public static readonly IReadOnlyDictionary<string, double> Hues = new Dictionary<string, double>
    {
        ["red"] = 355, ["orange"] = 25, ["yellow"] = 45, ["green"] = 105,
        ["teal"] = 170, ["blue"] = 220, ["purple"] = 270, ["pink"] = 320,
    };

    // 색상각을 고를 때 볼 테마 색. 글자색과 회색 계열은 빼고, 채도가 낮은 색도 뺀다.
    static readonly string[] AccentKeys =
    [
        "heading1", "heading2", "heading3", "heading4", "heading5", "heading6",
        "strong", "emphasis", "code", "link", "url", "marker", "quote",
    ];

    // 색상각이 hue에 가장 가까운 테마 색. 어울리는 색이 없으면 글자색이다.
    public Color Accent(double hue)
    {
        Color? best = null;
        var bestDistance = double.MaxValue;
        foreach (var key in AccentKeys)
        {
            if (!Palette.TryGetValue(key, out var hex) || Parse(hex) is not { } color) continue;
            var (h, s) = HueAndSaturation(color);
            if (s < 0.3) continue;
            var distance = Math.Abs(h - hue) % 360;
            distance = Math.Min(distance, 360 - distance);
            if (distance < bestDistance)
            {
                best = color;
                bestDistance = distance;
            }
        }
        return best ?? Color("foreground");
    }

    public SolidColorBrush AccentBrush(double hue)
    {
        var brush = new SolidColorBrush(Accent(hue));
        brush.Freeze();
        return brush;
    }

    static (double Hue, double Saturation) HueAndSaturation(Color color)
    {
        double r = color.R / 255.0, g = color.G / 255.0, b = color.B / 255.0;
        double max = Math.Max(r, Math.Max(g, b)), min = Math.Min(r, Math.Min(g, b)), delta = max - min;
        if (delta == 0) return (0, 0);
        var hue = max == r ? 60 * ((g - b) / delta % 6) : max == g ? 60 * ((b - r) / delta + 2) : 60 * ((r - g) / delta + 4);
        if (hue < 0) hue += 360;
        var lightness = (max + min) / 2;
        return (hue, delta / (1 - Math.Abs(2 * lightness - 1)));
    }

    public static Color? Parse(string hex)
    {
        if (!hex.StartsWith('#') || hex.Length is not (7 or 9) || !uint.TryParse(hex.AsSpan(1), System.Globalization.NumberStyles.HexNumber, null, out var value)) return null;
        var rgba = hex.Length == 9 ? value : value << 8 | 0xFF;
        return System.Windows.Media.Color.FromArgb((byte)rgba, (byte)(rgba >> 24), (byte)(rgba >> 16), (byte)(rgba >> 8));
    }

    // 실행 파일에 넣은 테마를 읽는다.
    public static List<Theme> LoadEmbedded()
    {
        var assembly = typeof(Theme).Assembly;
        var themes = new List<Theme>();
        foreach (var name in assembly.GetManifestResourceNames().Where(name => name.StartsWith("themes/")))
        {
            using var stream = assembly.GetManifestResourceStream(name);
            if (stream is not null && Read(stream) is { } theme) themes.Add(theme);
        }
        return Sorted(themes);
    }

    // 폴더의 테마를 읽는다. 테스트가 spec/themes를 바로 읽는다.
    public static List<Theme> LoadFolder(string folder)
    {
        var themes = new List<Theme>();
        foreach (var file in Directory.GetFiles(folder, "*.json"))
        {
            using var stream = File.OpenRead(file);
            if (Read(stream) is { } theme) themes.Add(theme);
        }
        return Sorted(themes);
    }

    static Theme? Read(Stream stream)
    {
        try
        {
            return JsonSerializer.Deserialize<Theme>(stream, Options);
        }
        catch (JsonException)
        {
            return null;
        }
    }

    static List<Theme> Sorted(IEnumerable<Theme> themes) => themes
        .OrderBy(theme => Array.IndexOf(Order, theme.Id) is var rank and >= 0 ? rank : Order.Length)
        .ThenBy(theme => theme.Name, StringComparer.Ordinal)
        .ToList();
}
