using System.IO;

namespace MdPad;

// 글쓰기 규칙 하나. Details는 규칙 아래에 들여 쓴 설명이고, Line은 규칙 노트에서의 줄(0부터)이다.
sealed record WritingRule(string Title, List<string> Details, int Line);

// 글을 쓰며 옆에 띄워 두고 볼 규칙. 이름에 "규칙"이 든 가장 가까운 노트에서 읽는다.
// 제목에 규칙·기준·원칙이 든 구역의 맨 바깥 목록이 규칙이고, 그런 구역이 없으면 굵은 글로 시작하는 목록이다.
static class WritingRules
{
    static readonly string[] SectionWords = ["규칙", "기준", "원칙"];

    public static bool IsRulesFile(string path) =>
        Path.GetExtension(path).ToLowerInvariant() is ".md" or ".markdown" && Path.GetFileNameWithoutExtension(path).Contains("규칙");

    public static List<string> FilesFor(string source, string notesRoot, CancellationToken token) =>
        SettingTerms.Nearest(SceneVersions.SourceOf(source) ?? source, notesRoot, IsRulesFile, token);

    public static List<WritingRule> Read(string text)
    {
        var all = new List<(WritingRule Rule, bool InSection, bool Bold)>();
        var map = new Outline.Map(text);
        var headings = map.Headings.ToDictionary(heading => heading.Line, heading => heading.Level);

        // 규칙 구역의 제목 단계. 0이면 규칙 구역이 아니다. 노트의 제목(1단계)에는 늘 "규칙"이 있으므로 세지 않는다.
        var section = 0;
        WritingRule? current = null;
        for (var i = 0; i < map.Spans.Count; i++)
        {
            var line = text[map.Spans[i].Start..map.Spans[i].End].TrimEnd();
            if (headings.TryGetValue(i, out var level))
            {
                current = null;
                if (section == 0 || level <= section) section = level > 1 && SectionWords.Any(Outline.HeadingText(line).Contains) ? level : 0;
                continue;
            }
            if (line.Length == 0) continue;
            if (!map.IsCode(i) && Item(line) is { } item)
            {
                current = new WritingRule(Plain(item), [], i);
                all.Add((current, section > 0, item.StartsWith("**")));
            }
            else if (current is not null && char.IsWhiteSpace(line[0]))
            {
                var detail = line.TrimStart();
                var depth = (line.Length - detail.Length) / 2;
                current.Details.Add(new string(' ', Math.Max(0, depth - 1) * 2) + (Item(detail) is { } inner ? "· " + Plain(inner) : Plain(detail)));
            }
            else current = null;
        }
        var chosen = all.Any(found => found.InSection) ? all.Where(found => found.InSection) : all.Where(found => found.Bold);
        return chosen.Select(found => found.Rule).ToList();
    }

    // 들여 쓰지 않은 목록 줄이면 기호 뒤의 글.
    static string? Item(string line)
    {
        if (line.Length > 2 && line[0] is '-' or '*' or '+' && line[1] == ' ') return line[2..].Trim();
        var digits = 0;
        while (digits < line.Length && char.IsAsciiDigit(line[digits])) digits++;
        return digits > 0 && line.Length > digits + 2 && line[digits] is '.' or ')' && line[digits + 1] == ' ' ? line[(digits + 2)..].Trim() : null;
    }

    static string Plain(string text) => MarkdownLinks.WithoutAddresses(text).Replace("**", "").Replace("`", "").Replace("[ ] ", "").Trim();
}
