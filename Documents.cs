using System.IO;
using System.Text;
using System.Text.RegularExpressions;
using ICSharpCode.AvalonEdit.Document;

namespace MdPad;

// 편집기에 올렸다 내렸다 하는 문서 하나의 화면 상태. 실행 취소 기록은 TextDocument가 갖고 있어서 그대로 남는다.
sealed class DocumentState(TextDocument document)
{
    public TextDocument Document { get; } = document;

    public int Caret { get; set; }

    public double ScrollOffset { get; set; }

    public List<(int Start, int End)> ClosedFolds { get; set; } = [];

    public (int Start, int End)? NarrowRange { get; set; }

    // Vim의 m a 같은 마크. 글을 고쳐도 같은 자리를 따라간다.
    public Dictionary<char, TextAnchor> Marks { get; } = [];

    public bool IsClosed { get; set; }
}

// Vim의 Ctrl+O, Ctrl+I가 다니는 점프 기록. 문서를 넘나든다.
sealed class JumpList
{
    const int MaxEntries = 100;

    readonly List<(DocumentState Document, TextAnchor Anchor)> _entries = [];
    int _index;

    public IEnumerable<(DocumentState Document, int Offset)> Entries =>
        _entries.Where(entry => !entry.Document.IsClosed).Select(entry => (entry.Document, entry.Anchor.Offset)).Reverse();

    // 점프하기 전 자리를 기록한다. 같은 줄의 옛 기록은 지운다.
    public void Push(DocumentState document, int offset)
    {
        Add(document, offset);
        _index = _entries.Count;
    }

    public (DocumentState Document, int Offset)? Back(DocumentState document, int offset)
    {
        // 맨 끝에서 돌아갈 때는 지금 자리도 남겨서 Ctrl+I로 돌아올 수 있게 한다. Vim처럼 같은 줄의 기록을 지우지 않으므로 한 줄 안의 점프도 되돌아간다.
        if (_index >= _entries.Count)
        {
            Append(document, offset);
            _index = _entries.Count - 1;
        }

        for (var i = _index - 1; i >= 0; i--)
        {
            if (_entries[i].Document.IsClosed) continue;

            _index = i;
            return (_entries[i].Document, _entries[i].Anchor.Offset);
        }
        return null;
    }

    public (DocumentState Document, int Offset)? Forward()
    {
        for (var i = _index + 1; i < _entries.Count; i++)
        {
            if (_entries[i].Document.IsClosed) continue;

            _index = i;
            return (_entries[i].Document, _entries[i].Anchor.Offset);
        }
        return null;
    }

    void Add(DocumentState document, int offset)
    {
        var line = document.Document.GetLineByOffset(offset).LineNumber;
        _entries.RemoveAll(entry => entry.Document == document && document.Document.GetLineByOffset(entry.Anchor.Offset).LineNumber == line);
        Append(document, offset);
    }

    void Append(DocumentState document, int offset)
    {
        var anchor = document.Document.CreateAnchor(offset);
        anchor.SurviveDeletion = true;
        _entries.Add((document, anchor));
        if (_entries.Count > MaxEntries) _entries.RemoveAt(0);
    }
}

// 열린 문서 목록과 순서. 바로 전에 보던 문서도 기억한다.
sealed class DocumentList<T> where T : class
{
    readonly List<T> _items = [];
    readonly List<T> _recentlyUsed = [];

    public IReadOnlyList<T> Items => _items;

    public T? Current { get; private set; }

    public void Add(T item)
    {
        var at = Current is null ? _items.Count : _items.IndexOf(Current) + 1;
        _items.Insert(at, item);
    }

    public void Use(T item)
    {
        Current = item;
        _recentlyUsed.Remove(item);
        _recentlyUsed.Insert(0, item);
    }

    public void Remove(T item)
    {
        _items.Remove(item);
        _recentlyUsed.Remove(item);
        if (Current == item) Current = null;
    }

    public T? Next(int direction)
    {
        if (Current is null || _items.Count < 2) return null;

        var index = _items.IndexOf(Current);
        return _items[(index + direction + _items.Count) % _items.Count];
    }

    // 바로 전에 보던 문서.
    public T? Other => ByRecentUse().FirstOrDefault(item => item != Current);

    // 최근에 본 순서. 지금 문서는 맨 뒤에 둔다.
    public List<T> ByRecentUse()
    {
        var order = _recentlyUsed.Concat(_items.Except(_recentlyUsed)).Where(item => item != Current).ToList();
        if (Current is not null) order.Add(Current);
        return order;
    }
}

// 창에 열린 문서 하나.
sealed class OpenDocument(DocumentState state, RecoveryStore recovery)
{
    public DocumentState State { get; } = state;

    public RecoveryStore Recovery { get; } = recovery;

    public string? Path { get; set; }

    public string SavedText { get; set; } = "";

    public string Newline { get; set; } = "\n";

    public string? BaseHash { get; set; }

    public string Name => Path is null ? "제목 없음" : System.IO.Path.GetFileName(Path);

    // 글이 아니라 그림 파일을 연 문서. 칸에는 그림을 보여 주고, 글은 비어 있으며 고치거나 저장하지 않는다.
    public bool IsImage { get; set; }

    // 그림은 저장할 글이 없다. 그림 파일을 빈 글로 덮어쓰는 일이 없도록 고친 것으로 치지 않는다.
    public bool IsDirty => !IsImage && State.Document.Text != SavedText;

    // 파일에 쓸 글. 편집 중 섞인 줄바꿈을 원래 파일의 방식(LF 또는 CRLF)으로 맞춘다.
    public string FileContent(string text)
    {
        var content = text.Replace("\r\n", "\n");
        return Newline == "\r\n" ? content.Replace("\n", "\r\n") : content;
    }

    // 파일의 글이 마지막으로 저장한 그대로인가. 편집기의 글에는 줄바꿈이 섞여 있을 수 있어 파일에 쓴 모양으로 견준다.
    public bool IsSavedAs(string fileText) => FileContent(SavedText) == fileText;

    // 다른 파일이 이 자리에 들어와도 잃을 것이 없는 문서.
    public bool IsBlank => Path is null && State.Document.TextLength == 0;

    public bool IsInside(string folderOrFile) => Path is not null && FileTree.IsInside(Path, folderOrFile);
}

// 문서 탭 하나. 내용이 같으면 탭을 다시 만들지 않는다.
sealed record DocumentTab(OpenDocument Document, string Label, bool IsCurrent)
{
    public string Tooltip => Document.Path ?? Document.Name;

    // UI Automation이 이 글을 항목 이름으로 쓴다.
    public override string ToString() => Label;
}

// 마크다운 링크 읽기.
static partial class MarkdownLinks
{
    [GeneratedRegex(@"!?\[([^\]\n]*)\]\(\s*<?([^)\s>]*)>?(?:\s+""[^""\n]*"")?\s*\)")]
    private static partial Regex InlineLink();

    [GeneratedRegex(@"<(https?://[^>\s]+)>|(?:https?://|www\.)[^\s<>()\[\]]+")]
    private static partial Regex BareLink();

    [GeneratedRegex(@"(`+)(?!`).*?(?<!`)\1(?!`)")]
    private static partial Regex InlineCode();

    // 줄에 있는 []() 링크와 이미지의 주소와 그 자리. 인라인 코드 안의 것은 링크가 아니므로 뺀다.
    public static List<(int Start, string Target)> Addresses(string line)
    {
        if (!line.Contains("](")) return [];

        var code = InlineCode().Matches(line);
        return InlineLink().Matches(line)
            .Where(link => !code.Any(span => link.Index >= span.Index && link.Index < span.Index + span.Length))
            .Select(link => (link.Groups[2].Index, link.Groups[2].Value))
            .ToList();
    }

    // 줄에 있는 []() 링크의 글과 주소. 이미지와 인라인 코드 안의 것은 뺀다.
    public static List<(string Text, string Target)> Links(string line)
    {
        if (!line.Contains("](")) return [];

        var code = InlineCode().Matches(line);
        return InlineLink().Matches(line)
            .Where(link => link.Value[0] != '!' && link.Groups[2].Length > 0 && !code.Any(span => link.Index >= span.Index && link.Index < span.Index + span.Length))
            .Select(link => (link.Groups[1].Value, link.Groups[2].Value))
            .ToList();
    }

    // []() 링크를 그 글로 바꾼다.
    public static string WithoutAddresses(string text) => InlineLink().Replace(text, "$1");

    // 줄의 column 칸에 있는 링크 주소. 없으면 null.
    public static string? At(string line, int column)
    {
        foreach (Match match in InlineLink().Matches(line))
        {
            if (column >= match.Index && column < match.Index + match.Length) return match.Groups[2].Value;
        }
        foreach (Match match in BareLink().Matches(line))
        {
            if (column >= match.Index && column < match.Index + match.Length)
            {
                var url = match.Groups[1].Success ? match.Groups[1].Value : match.Value.TrimEnd('.', ',', ';', ':', '!', '?');
                return url.StartsWith("www.", StringComparison.OrdinalIgnoreCase) ? "https://" + url : url;
            }
        }
        return null;
    }

    public static bool IsWebAddress(string target) =>
        target.StartsWith("http://", StringComparison.OrdinalIgnoreCase)
        || target.StartsWith("https://", StringComparison.OrdinalIgnoreCase);

    // 입력한 주소가 파일 목록에서 고르는 것이 아니라 웹 주소인가.
    public static bool LooksLikeWebAddress(string text) =>
        IsWebAddress(text) || text.StartsWith("www.", StringComparison.OrdinalIgnoreCase);

    // 파일 경로와 #제목 부분으로 나눈다. %20 같은 표기는 푼다.
    public static (string Path, string? Anchor) SplitTarget(string target)
    {
        var hash = target.IndexOf('#');
        var path = hash >= 0 ? target[..hash] : target;
        var anchor = hash >= 0 ? target[(hash + 1)..] : null;
        return (Uri.UnescapeDataString(path), anchor is null ? null : Uri.UnescapeDataString(anchor));
    }

    // 링크가 가리키는 파일. /로 시작하면 projectRoot(작업 폴더) 기준이고, 확장자가 없으면 .md도 찾아본다. 없으면 null.
    public static string? ResolveFile(string path, string documentFolder, string projectRoot)
    {
        var relative = path.Replace('/', Path.DirectorySeparatorChar);
        var candidate = relative.StartsWith(Path.DirectorySeparatorChar)
            ? Path.Combine(projectRoot, relative.TrimStart(Path.DirectorySeparatorChar))
            : Path.Combine(documentFolder, relative);
        var full = Path.GetFullPath(candidate);
        if (File.Exists(full)) return full;
        return Path.GetExtension(full).Length == 0 && File.Exists(full + ".md") ? full + ".md" : null;
    }

    // 링크에 넣을 파일 주소: 지금 문서 기준의 상대 경로이고, 공백은 %20으로 쓴다.
    public static string AddressFor(string file, string documentFolder) =>
        Path.GetRelativePath(documentFolder, file).Replace(Path.DirectorySeparatorChar, '/').Replace(" ", "%20");

    // GitHub 방식의 제목 주소: 소문자로, 공백은 -로, 기호는 뺀다.
    public static string Slug(string heading)
    {
        var slug = new StringBuilder();
        foreach (var c in heading.Trim().ToLowerInvariant())
        {
            if (char.IsLetterOrDigit(c) || c is '-' or '_') slug.Append(c);
            else if (c == ' ') slug.Append('-');
        }
        return slug.ToString();
    }
}
