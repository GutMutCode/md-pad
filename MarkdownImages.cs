using System.IO;
using System.Text.RegularExpressions;

namespace MdPad;

// 글 속의 이미지(![대체 글](주소))와 이미지 파일 읽기에 쓰는 규칙. 화면에 그리는 일은 InlineImages와 EditorPane이 한다.
static partial class MarkdownImages
{
    // 이미지 하나. Start~End는 !부터 닫는 괄호까지이고, Target은 괄호 안의 주소다.
    public readonly record struct Image(int Start, int End, string Target);

    // 색 칠하기의 주소 칸 "(주소 "제목")"에서 주소만 뗀다.
    [GeneratedRegex(@"^\(\s*<?([^)\s>]+)>?(?:\s+""[^""\n]*"")?\s*\)$")]
    private static partial Regex Address();

    // 글에 있는 이미지를 차례대로 돌려준다. 색 칠하기(MarkdownHighlight.Spans)의 결과에서 찾으므로 코드 안의 것은 빠진다.
    public static List<Image> Find(string text, IReadOnlyList<MarkdownHighlight.Span> spans)
    {
        var images = new List<Image>();
        for (var i = 0; i + 1 < spans.Count; i++)
        {
            var link = spans[i];
            if (link.Kind != MarkdownHighlight.Kind.Link || text[link.Start] != '!') continue;
            if (spans[i + 1] is not { Kind: MarkdownHighlight.Kind.Url } url || url.Start != link.End) continue;

            var address = Address().Match(text, url.Start, url.Length);
            if (address.Success) images.Add(new Image(link.Start, url.End, address.Groups[1].Value));
        }
        images.Sort((a, b) => a.Start.CompareTo(b.Start));
        return images;
    }

    // Windows가 따로 설치한 것 없이 그리는 그림 형식. SVG는 그리지 못하고 글로 열린다.
    static readonly HashSet<string> Extensions = new(StringComparer.OrdinalIgnoreCase)
    {
        ".png", ".jpg", ".jpeg", ".gif", ".bmp", ".ico", ".tif", ".tiff", ".webp",
    };

    public static bool IsImageFile(string path) => Extensions.Contains(Path.GetExtension(path));

    // 이미지 주소가 가리키는 파일의 경로. 파일이 있는지는 보지 않는다.
    // 웹 주소와 그림이 아닌 파일은 null이다. /로 시작하면 projectRoot 기준이고, 저장하지 않은 문서(documentFolder가 null)에서는 전체 경로만 된다.
    public static string? FilePath(string target, string? documentFolder, string? projectRoot)
    {
        if (target.Contains("://") || target.StartsWith("data:", StringComparison.OrdinalIgnoreCase)) return null;

        try
        {
            var (path, _) = MarkdownLinks.SplitTarget(target);
            if (path.Length == 0 || !IsImageFile(path)) return null;

            var relative = path.Replace('/', Path.DirectorySeparatorChar);
            if (relative.StartsWith(Path.DirectorySeparatorChar) && !relative.StartsWith(@"\\"))
                return projectRoot is null ? null : Path.GetFullPath(Path.Combine(projectRoot, relative.TrimStart(Path.DirectorySeparatorChar)));
            if (Path.IsPathFullyQualified(relative)) return Path.GetFullPath(relative);
            return documentFolder is null ? null : Path.GetFullPath(Path.Combine(documentFolder, relative));
        }
        catch (Exception ex) when (ex is ArgumentException or NotSupportedException or PathTooLongException or UriFormatException)
        {
            return null;
        }
    }

    // 그림을 maxWidth×maxHeight 안에 들어가게 줄인 크기. 비율은 지키고, 작은 그림을 키우지는 않는다.
    public static (double Width, double Height) Fit(double width, double height, double maxWidth, double maxHeight)
    {
        if (width <= 0 || height <= 0) return (0, 0);

        var scale = Math.Min(1, Math.Min(maxWidth / width, maxHeight / height));
        if (!(scale > 0)) return (0, 0);
        return (Math.Max(1, Math.Round(width * scale)), Math.Max(1, Math.Round(height * scale)));
    }
}
