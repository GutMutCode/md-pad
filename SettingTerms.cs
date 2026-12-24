using System.IO;

namespace MdPad;

// 설정 노트의 항목 하나. Term은 항목의 이름, Body는 그 줄이나 제목 아래 첫 줄의 설명이다.
sealed record SettingTerm(string Term, string Body, string Heading, SearchHit Hit);

// 원고의 단어로 설정 노트의 항목을 찾는다. 설정 노트는 파일 이름에 설정·세계관·용어·인물이 든 노트이고,
// 항목은 제목, 표의 첫 칸, 굵은 글로 시작하는 목록이다.
static class SettingTerms
{
    static readonly string[] FileWords = ["설정", "세계관", "용어", "인물"];

    // 조사로 볼 끝 글자의 가장 긴 길이(염주에게서는).
    const int MaxEnding = 4;

    public static bool IsSettingsFile(string path) =>
        Path.GetExtension(path).ToLowerInvariant() is ".md" or ".markdown"
        && FileWords.Any(Path.GetFileNameWithoutExtension(path).Contains);

    // 글과 가장 가까운 설정 노트. 글의 폴더와 그 아래에서 찾고, 없으면 글 폴더까지 한 단계씩 올라간다.
    // 다른 작품의 설정이 섞이지 않게, 찾은 단계에서 멈춘다.
    public static List<string> FilesFor(string source, string notesRoot, CancellationToken token) =>
        Nearest(SceneVersions.SourceOf(source) ?? source, notesRoot, IsSettingsFile, token);

    public static List<string> Nearest(string source, string notesRoot, Func<string, bool> wanted, CancellationToken token)
    {
        source = Path.GetFullPath(source);
        var folder = Path.GetDirectoryName(source)!;
        var root = FileTree.Normalize(notesRoot);
        var templates = Templates.Folder(root);
        while (true)
        {
            var files = ProjectFiles.List(folder, token)
                .Where(file => wanted(file) && !SceneVersions.IsVersion(file) && !FileTree.SamePath(file, source) && !FileTree.IsInside(file, templates))
                .ToList();
            if (files.Count > 0 || FileTree.SamePath(folder, root) || !FileTree.IsInside(folder, root)) return files;
            if (Path.GetDirectoryName(folder) is not { } parent) return files;
            folder = parent;
        }
    }

    public static List<SettingTerm> Read(string file, string text)
    {
        var terms = new List<SettingTerm>();
        var map = new Outline.Map(text);
        string Line(int i) => text[map.Spans[i].Start..map.Spans[i].End];

        var heading = "";
        var inTable = false;
        for (var i = 0; i < map.Spans.Count; i++)
        {
            if (map.IsCode(i)) continue;
            var line = Line(i);
            var trimmed = line.Trim();
            var column = line.Length - line.TrimStart().Length;
            if (map.NearestHeading(i) == i)
            {
                heading = Plain(Outline.HeadingText(line));
                var body = Enumerable.Range(i + 1, map.Spans.Count - i - 1).TakeWhile(next => map.NearestHeading(next) == i)
                    .Select(next => Plain(Line(next).Trim().TrimStart('>', '-', ' '))).FirstOrDefault(next => next.Length > 0) ?? "";
                terms.Add(new SettingTerm(heading, body, "", new SearchHit(file, i, 0, trimmed)));
                inTable = false;
                continue;
            }

            if (trimmed.StartsWith('|'))
            {
                // 표의 머리와 그 아래 줄표는 항목이 아니다.
                var cells = trimmed.Trim('|').Split('|').Select(cell => cell.Trim()).ToList();
                if (cells.All(cell => cell.Length > 0 && cell.Trim(':', '-').Length == 0)) inTable = true;
                else if (inTable && Plain(cells[0]) is { Length: > 0 } name)
                    terms.Add(new SettingTerm(name, Plain(string.Join(" · ", cells.Skip(1))), heading, new SearchHit(file, i, column, trimmed)));
                continue;
            }
            inTable = false;

            var item = trimmed;
            var mark = 0;
            while (mark < item.Length && char.IsAsciiDigit(item[mark])) mark++;
            if (mark > 0 && item.Length > mark && item[mark] is '.' or ')') item = item[(mark + 1)..].TrimStart();
            else if (item.StartsWith("- ") || item.StartsWith("* ") || item.StartsWith("+ ")) item = item[2..].TrimStart();
            else continue;

            if (!item.StartsWith("**") || item.IndexOf("**", 2, StringComparison.Ordinal) is not (> 2 and var end)) continue;
            terms.Add(new SettingTerm(Plain(item[2..end]), Plain(item[(end + 2)..].TrimStart(' ', ':', '—', '-')), heading, new SearchHit(file, i, column, trimmed)));
        }
        return terms;
    }

    static string Plain(string text) => MarkdownLinks.WithoutAddresses(text).Replace("**", "").Replace("*", "").Replace("`", "").Trim();

    // 단어에 맞는 항목. 이름이 같은 것, 이름에 든 것, 설명에 든 것 차례다.
    // 조사가 붙은 단어(염주를)는 끝에서 한 글자씩 떼며 찾는다. 떼고 남는 글은 두 글자 이상이다.
    public static List<SettingTerm> Match(IReadOnlyList<SettingTerm> terms, string word)
    {
        word = word.Trim();
        if (word.Length == 0) return [];

        var found = new List<SettingTerm>();
        if (Stem(word, terms.Select(term => term.Term)) is { } name)
            found.AddRange(terms.Where(term => Has(term.Term, name)).OrderBy(term => term.Term.Equals(name, StringComparison.OrdinalIgnoreCase) ? 0 : 1).ThenBy(term => term.Term.Length));
        if (Stem(word, terms.Select(term => term.Body)) is { } said)
            found.AddRange(terms.Where(term => Has(term.Body, said) && !found.Contains(term)).ToList());
        return found;
    }

    static string? Stem(string word, IEnumerable<string> texts)
    {
        var all = texts.ToList();
        for (var length = word.Length; length >= Math.Max(Math.Min(2, word.Length), word.Length - MaxEnding); length--)
        {
            var part = word[..length].TrimEnd();
            if (all.Any(text => Has(text, part))) return part;
        }
        return null;
    }

    static bool Has(string text, string part) => text.Contains(part, StringComparison.OrdinalIgnoreCase);

    // index에 있는 단어. 단어 바로 뒤에 있어도 그 단어다. 없으면 "".
    public static string WordAt(string text, int index)
    {
        var start = Math.Clamp(index, 0, text.Length);
        var end = start;
        while (start > 0 && char.IsLetterOrDigit(text[start - 1])) start--;
        while (end < text.Length && char.IsLetterOrDigit(text[end])) end++;
        return text[start..end];
    }

    public static List<SettingTerm> Find(string source, string notesRoot, string word, CancellationToken token)
    {
        var terms = new List<SettingTerm>();
        foreach (var file in FilesFor(source, notesRoot, token))
        {
            token.ThrowIfCancellationRequested();
            try
            {
                if (TextFile.Read(file) is { } text) terms.AddRange(Read(file, text));
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
                // 읽을 수 없는 설정 노트는 건너뛴다.
            }
        }
        return Match(terms, word);
    }
}
