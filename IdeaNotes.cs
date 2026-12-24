using System.Text.RegularExpressions;

namespace MdPad;

// 대화하다 나온 생각을 쌓는 노트. 날짜 제목 아래에 한 줄씩 더하고, AI가 꺼낸 말에는 (AI)를 붙여 사용자의 말과 가른다.
static partial class IdeaNotes
{
    public const string FileName = "아이디어_모음.md";

    [GeneratedRegex(@"\s+")]
    private static partial Regex Blanks();

    // kind: decision(정한 것), question(아직 답하지 않은 질문), 그 밖에는 떠오른 생각.
    public static string Line(string text, string kind, bool fromAi)
    {
        var mark = kind switch { "question" => "[ ] ", "decision" => "정함: ", _ => "" };
        return $"- {mark}{(fromAi ? "(AI) " : "")}{Blanks().Replace(text, " ").Trim()}";
    }

    // 같은 줄이 이미 있으면 null.
    public static string? Add(string existing, string line, DateTime date)
    {
        var newline = existing.Contains("\r\n") ? "\r\n" : "\n";
        var lines = existing.Replace("\r\n", "\n").Split('\n').ToList();
        if (lines.Any(old => old.Trim() == line || old.Trim().Replace("- [x] ", "- [ ] ") == line)) return null;
        while (lines.Count > 0 && lines[^1].Trim().Length == 0) lines.RemoveAt(lines.Count - 1);

        if (lines.Count == 0) lines.Add("# 아이디어 모음");
        var today = $"## {date:yyyy-MM-dd}";
        if (lines.FindLast(old => old.StartsWith("## ") || old.StartsWith("# "))?.TrimEnd() != today) lines.AddRange(["", today, ""]);
        lines.Add(line);
        return string.Join(newline, lines) + newline;
    }
}
