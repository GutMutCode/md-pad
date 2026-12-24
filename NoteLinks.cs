using System.IO;
using System.Text;
using System.Text.RegularExpressions;

namespace MdPad;

// 새 노트로 뺄 구역. Start와 Length는 글에서의 자리이고, 구역 뒤의 빈 줄은 넣지 않는다.
sealed record NoteSection(int Start, int Length, string Title);

// 구역을 뺀 결과. 새 노트의 글과, 원래 글의 Start부터 Length만큼을 대신할 글이다.
sealed record ExtractedNote(string NoteText, int Start, int Length, string Replacement);

// 노트 사이를 잇는 일: 구역을 새 노트로 빼기, 이 노트를 가리키는 노트 찾기, 여러 노트의 빈 체크박스 모으기.
// 창과 분리되어 있어 로직 테스트로 확인한다.
static partial class NoteLinks
{
    const long MaxFileSize = 5 * 1024 * 1024;

    [GeneratedRegex(@"^[A-Za-z][A-Za-z0-9+.\-]*:")]
    private static partial Regex Scheme();

    // index가 있는 구역(하위 제목 포함). 제목 아래가 아니면 null.
    public static NoteSection? SectionAt(string text, int index)
    {
        var map = new Outline.Map(text);
        if (map.SectionLines(map.Locate(index), includeTrailingBlanks: false) is not { } lines) return null;

        var heading = map.Spans[lines.First];
        var start = heading.Start;
        return new NoteSection(start, map.Spans[lines.Last].End - start, PlainTitle(Outline.HeadingText(text[heading.Start..heading.End])));
    }

    // 제목에서 링크는 글만 남기고 대괄호를 뺀다. 링크의 글로 다시 쓰므로 대괄호가 있으면 링크가 깨진다.
    public static string PlainTitle(string heading) => WithoutBrackets(MarkdownLinks.WithoutAddresses(heading));

    static string WithoutBrackets(string text) => text.Replace("[", "").Replace("]", "").Trim();

    // 구역을 새 노트의 글로 바꾼다. 맨 위 제목이 1단계가 되도록 하위 제목까지 같은 만큼 올리고, 원래 글과 새 노트가 서로 링크한다.
    public static ExtractedNote Extract(string text, NoteSection section, string sourcePath, string notePath, string title, string newline)
    {
        var sourceFolder = Path.GetDirectoryName(sourcePath)!;
        var noteFolder = Path.GetDirectoryName(notePath)!;
        var body = text.Substring(section.Start, section.Length);
        var map = new Outline.Map(body);
        var promote = map.Headings[0].Level - 1;
        var anchors = map.Headings
            .Select(heading => MarkdownLinks.Slug(Outline.HeadingText(body[map.Spans[heading.Line].Start..map.Spans[heading.Line].End])))
            .ToHashSet();
        var headings = map.Headings.Select(heading => heading.Line).ToHashSet();

        var lines = new List<string>
        {
            $"# {title}",
            "",
            $"> 나온 곳: [{WithoutBrackets(Path.GetFileNameWithoutExtension(sourcePath))}]({Address(sourcePath, noteFolder)})",
        };
        for (var i = 1; i < map.Spans.Count; i++)
        {
            var line = body[map.Spans[i].Start..map.Spans[i].End];
            if (i == 1 && line.Trim().Length > 0) lines.Add("");
            if (headings.Contains(i)) line = line[promote..];
            lines.Add(map.IsCode(i) ? line : Rebase(line, sourcePath, sourceFolder, noteFolder, anchors));
        }

        // 링크가 앞뒤 문단에 붙지 않게 빈 줄로 띄운다.
        var before = text[..section.Start];
        var after = text[(section.Start + section.Length)..];
        var replacement = new StringBuilder();
        if (before.Length > 0 && !EndsWithBlankLine(before)) replacement.Append(newline);
        replacement.Append($"[{WithoutBrackets(title)}]({Address(notePath, sourceFolder)})");
        if (after.Trim().Length > 0 && !StartsWithBlankLine(after)) replacement.Append(newline);

        return new ExtractedNote(string.Join(newline, lines) + newline, section.Start, section.Length, replacement.ToString());
    }

    static bool EndsWithBlankLine(string before)
    {
        var spans = Outline.LineSpans(before);
        return spans.Count < 2 || before[spans[^2].Start..spans[^2].End].Trim().Length == 0;
    }

    static bool StartsWithBlankLine(string after)
    {
        // after의 첫 줄은 구역 마지막 줄의 남은 자리라 비어 있다.
        var spans = Outline.LineSpans(after);
        return spans.Count < 2 || after[spans[1].Start..spans[1].End].Trim().Length == 0;
    }

    // 다른 폴더로 옮긴 줄의 상대 링크가 같은 파일을 가리키게 고친다.
    // #제목 링크는 그 제목이 함께 옮겨 왔으면 그대로 두고, 아니면 원래 글의 제목을 가리키게 한다.
    static string Rebase(string line, string sourcePath, string sourceFolder, string noteFolder, HashSet<string> movedAnchors)
    {
        var result = new StringBuilder(line);
        foreach (var (start, target) in MarkdownLinks.Addresses(line).AsEnumerable().Reverse())
        {
            if (target.Length == 0 || IsOutside(target) || target[0] is '/' or '\\') continue;

            var hash = target.IndexOf('#');
            var anchor = hash >= 0 ? target[hash..] : "";
            var (path, slug) = MarkdownLinks.SplitTarget(target);
            string address;
            if (path.Length == 0)
            {
                if (movedAnchors.Contains(MarkdownLinks.Slug(slug ?? ""))) continue;
                address = Address(sourcePath, noteFolder) + anchor;
            }
            else
            {
                if (FileTree.SamePath(sourceFolder, noteFolder) || FullPath(path, sourceFolder) is not { } file) continue;
                address = Address(file, noteFolder) + anchor;
            }
            result.Remove(start, target.Length).Insert(start, address);
        }
        return result.ToString();
    }

    static bool IsOutside(string target) => MarkdownLinks.LooksLikeWebAddress(target) || Scheme().IsMatch(target);

    static string? FullPath(string path, string folder)
    {
        try
        {
            return Path.GetFullPath(Path.Combine(folder, path.Replace('/', Path.DirectorySeparatorChar)));
        }
        catch (Exception ex) when (ex is ArgumentException or NotSupportedException or PathTooLongException)
        {
            return null;
        }
    }

    // 괄호나 #이 든 파일 이름도 링크가 끊기지 않게 쓴다.
    public static string Address(string file, string folder) =>
        MarkdownLinks.AddressFor(file.Replace("%", "%25"), folder.Replace("%", "%25"))
            .Replace("#", "%23").Replace("(", "%28").Replace(")", "%29");

    // query와 같은 제목의 자리. 같은 제목이 없으면 query가 든 첫 제목, 그것도 없으면 null.
    public static int? HeadingStart(string text, string query)
    {
        var wanted = query.Trim().TrimStart('#').Trim();
        if (wanted.Length == 0) return null;

        var map = new Outline.Map(text);
        var headings = map.Headings
            .Select(heading => map.Spans[heading.Line])
            .Select(span => (span.Start, Title: Outline.HeadingText(text[span.Start..span.End])))
            .ToList();
        foreach (var (start, title) in headings)
        {
            if (title.Equals(wanted, StringComparison.OrdinalIgnoreCase)) return start;
        }
        foreach (var (start, title) in headings)
        {
            if (title.Contains(wanted, StringComparison.OrdinalIgnoreCase)) return start;
        }
        return null;
    }

    // target을 가리키는 링크가 있는 곳. 저장된 파일의 글을 보고, target 자신은 뺀다. /로 시작하는 링크는 root 기준이다.
    public static List<SearchHit> Backlinks(string root, string target, CancellationToken token)
    {
        var hits = new List<SearchHit>();
        target = Path.GetFullPath(target);
        foreach (var (file, text) in Notes(root, token))
        {
            if (FileTree.SamePath(file, target) || !text.Contains("](")) continue;

            var folder = Path.GetDirectoryName(file)!;
            var map = new Outline.Map(text);
            for (var line = 0; line < map.Spans.Count; line++)
            {
                if (map.IsCode(line)) continue;

                var content = text[map.Spans[line].Start..map.Spans[line].End];
                foreach (var (start, address) in MarkdownLinks.Addresses(content))
                {
                    if (!PointsTo(address, folder, root, target)) continue;

                    hits.Add(new SearchHit(file, line, start, content.Trim()));
                    break;
                }
            }
        }
        return hits;
    }

    static bool PointsTo(string address, string folder, string root, string target)
    {
        if (address.Length == 0 || IsOutside(address)) return false;

        var path = MarkdownLinks.SplitTarget(address).Path;
        if (path.Length == 0) return false;

        var full = path[0] is '/' or '\\' ? FullPath(path.TrimStart('/', '\\'), root) : FullPath(path, folder);
        return full is not null
            && (FileTree.SamePath(full, target) || Path.GetExtension(full).Length == 0 && FileTree.SamePath(full + ".md", target));
    }

    // 노트마다의 빈 체크박스. 아직 아무 말도 쓰지 않은 것과 템플릿은 뺀다. Text는 체크박스 뒤의 글이다.
    public static List<(SearchHit Hit, string Heading)> OpenCheckboxes(string root, string notesRoot, CancellationToken token)
    {
        var found = new List<(SearchHit, string)>();
        var templates = Templates.Folder(notesRoot);
        foreach (var (file, text) in Notes(root, token))
        {
            if (FileTree.IsInside(file, templates) || !text.Contains("[ ]")) continue;

            var map = new Outline.Map(text);
            for (var line = 0; line < map.Spans.Count; line++)
            {
                if (map.IsCode(line)) continue;

                var content = text[map.Spans[line].Start..map.Spans[line].End];
                if (Outline.Checkbox(content) is not { Checked: false, Text: { Length: > 0 } item }) continue;

                var owner = map.NearestHeading(line);
                var heading = owner < 0 ? "" : Outline.HeadingText(text[map.Spans[owner].Start..map.Spans[owner].End]);
                found.Add((new SearchHit(file, line, content.Length - content.TrimStart().Length, item), heading));
            }
        }
        return found;
    }

    // 폴더의 마크다운 글. 읽을 수 없거나 UTF-8이 아니거나 너무 큰 파일은 건너뛴다.
    static IEnumerable<(string File, string Text)> Notes(string root, CancellationToken token)
    {
        foreach (var file in ProjectFiles.List(root, token))
        {
            token.ThrowIfCancellationRequested();
            if (Path.GetExtension(file).ToLowerInvariant() is not (".md" or ".markdown")) continue;

            // 남겨 둔 버전에는 원래 글의 링크와 체크박스가 그대로 들어 있어 두 번 나온다.
            if (SceneVersions.IsVersion(file)) continue;

            string? text;
            try
            {
                if (new FileInfo(file).Length > MaxFileSize) continue;
                text = TextFile.Read(file);
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
                continue;
            }
            if (text is not null) yield return (file, text);
        }
    }
}
