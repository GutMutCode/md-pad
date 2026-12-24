using System.IO;
using System.Text.RegularExpressions;

namespace MdPad;

// 읽다가 남긴 메모 하나. Quote는 메모가 붙은 글의 한 줄 안에 있는 글자 그대로다. 없으면 글 전체에 대한 메모다.
sealed record ReadingNote(string Comment, string Quote, bool Done);

// 읽기 메모: 글을 고치지 않고, 읽다가 걸린 곳에 메모를 붙인다.
// 메모는 글 옆의 "이름_읽기메모.md"에 체크박스로 쌓인다. 줄 번호가 아니라 인용한 글자로 자리를 찾으므로 글을 고쳐도 따라간다.
static partial class ReadingNotes
{
    public const string Suffix = "_읽기메모";

    // 문장을 닫는 글자. 뒤에 따라오는 닫는 따옴표와 괄호까지 한 문장이다.
    const string Enders = ".!?。…";
    const string Closers = "\"'”’」』)]*_";

    [GeneratedRegex(@"\s+")]
    private static partial Regex Blanks();

    public static string PathFor(string source) =>
        Path.Combine(Path.GetDirectoryName(source)!, Path.GetFileNameWithoutExtension(source) + Suffix + ".md");

    public static bool IsNotesFile(string path) =>
        Path.GetFileNameWithoutExtension(path).EndsWith(Suffix, StringComparison.OrdinalIgnoreCase);

    // 메모를 붙일 글자. 고른 글이 있으면 그 첫 줄, 없으면 커서가 있는 문장이다. 빈 줄이면 "".
    public static string QuoteAt(string text, int start, int length)
    {
        if (length > 0)
        {
            var selected = text.Substring(start, length).Split('\n').Select(line => line.Trim()).FirstOrDefault(line => line.Length > 0);
            if (selected is not null) return selected;
        }

        start = Math.Clamp(start, 0, text.Length);
        var from = start == 0 ? 0 : text.LastIndexOf('\n', start - 1) + 1;
        var to = text.IndexOf('\n', start);
        if (to < 0) to = text.Length;
        var row = text[from..to];
        var caret = start - from;

        var begin = 0;
        for (var i = 0; i < row.Length; i++)
        {
            if (!Enders.Contains(row[i])) continue;
            var end = i + 1;
            while (end < row.Length && (Enders.Contains(row[end]) || Closers.Contains(row[end]))) end++;

            // 3.5나 a.md의 점은 문장의 끝이 아니다.
            if (end < row.Length && !char.IsWhiteSpace(row[end])) continue;
            if (caret < end) return row[begin..end].Trim();
            begin = end;
            i = end - 1;
        }
        var rest = row[begin..].Trim();
        return rest.Length > 0 ? rest : row.Trim();
    }

    // 메모 파일의 글에 메모 하나를 더한다. existing이 비어 있으면 새로 만든다. 인용이 있는 제목으로 가는 링크를 함께 적는다.
    public static string Add(string existing, string source, string sourceText, string quote, string comment)
    {
        var newline = existing.Contains("\r\n") ? "\r\n" : "\n";
        var folder = Path.GetDirectoryName(source)!;
        var name = NoteLinks.PlainTitle(Path.GetFileNameWithoutExtension(source));
        var address = NoteLinks.Address(source, folder);

        var lines = new List<string>();
        if (existing.Trim().Length == 0)
        {
            existing = "";
            lines.AddRange([$"# {name.Replace('_', ' ')} 읽기 메모", "", $"> 읽은 글: [{name}]({address})", ""]);
        }
        lines.Add($"- [ ] {Blanks().Replace(comment, " ").Trim()}");
        quote = quote.Trim();
        if (quote.Length > 0)
        {
            var at = sourceText.IndexOf(quote, StringComparison.Ordinal);
            if (at >= 0)
            {
                var map = new Outline.Map(sourceText);
                var owner = map.NearestHeading(map.Locate(at));
                if (owner >= 0)
                {
                    var heading = Outline.HeadingText(sourceText[map.Spans[owner].Start..map.Spans[owner].End]);
                    lines.Add($"  자리: [{NoteLinks.PlainTitle(heading)}]({address}#{MarkdownLinks.Slug(heading)})");
                }
            }
            lines.Add($"  > {quote}");
        }

        var before = existing.TrimEnd('\r', '\n');
        return (before.Length > 0 ? before + newline + newline : "") + string.Join(newline, lines) + newline;
    }

    public static List<ReadingNote> Parse(string text)
    {
        var notes = new List<ReadingNote>();
        var map = new Outline.Map(text);
        for (var i = 0; i < map.Spans.Count; i++)
        {
            if (map.IsCode(i)) continue;
            var line = text[map.Spans[i].Start..map.Spans[i].End];
            if (Outline.Checkbox(line) is { } box) notes.Add(new ReadingNote(box.Text, "", box.Checked));
            else if (notes.Count > 0 && notes[^1].Quote.Length == 0 && char.IsWhiteSpace(line.FirstOrDefault()) && line.TrimStart().StartsWith('>'))
                notes[^1] = notes[^1] with { Quote = line.TrimStart()[1..].Trim() };
        }
        return notes;
    }

    // 아직 남은 메모와 글에서의 자리. 인용한 글이 고쳐져 없으면 자리는 -1이다.
    public static List<(ReadingNote Note, int Start)> Locate(IEnumerable<ReadingNote> notes, string sourceText) =>
        notes.Where(note => !note.Done && note.Comment.Length > 0)
            .Select(note => (note, note.Quote.Length == 0 ? -1 : sourceText.IndexOf(note.Quote, StringComparison.Ordinal)))
            .ToList();
}
