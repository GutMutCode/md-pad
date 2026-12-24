using System.Text.RegularExpressions;

namespace MdPad;

// 노트에서 AI가 꺼낸 말의 자리. 글쓴이의 말과 한눈에 구분하도록 편집기가 다른 색으로 그린다(MarkdownColorizer).
// 줄이 (AI)로 시작하면 그 줄이 AI의 말이다. (내가 맞다고 함)처럼 받아들였다고 적은 줄은 표시만 칠하고 글은 그대로 둔다.
// 그래서 칠해진 글은 아직 내 것으로 정하지 않은 말이다.
static partial class AiMarks
{
    // 인용, 목록 기호, 체크박스, "정함:" 뒤에 오는 (AI). (AI가 꺼냈고 …)처럼 괄호 안에 말이 더 있을 수 있다.
    [GeneratedRegex(@"^[ \t]*(?:>[ \t]?)*[ \t]*(?:(?:[-*+]|\d{1,9}[.)])[ \t]+)?(?:\[[ xX]\][ \t]+)?(?:정함:[ \t]*)?(?<tag>\(AI(?![A-Za-z0-9])[^)\r\n]*\))")]
    private static partial Regex Opening();

    [GeneratedRegex(@"\(AI(?![A-Za-z0-9])[^)\r\n]*내가[^)\r\n]*\)")]
    private static partial Regex TakenTag();

    [GeneratedRegex(@"\(내가 [^)\r\n]*\)[ \t]*$")]
    private static partial Regex Taken();

    [GeneratedRegex(@"^ {0,3}(`{3,}|~{3,})")]
    private static partial Regex Fence();

    // 칠할 자리. 한 줄을 넘지 않는다.
    public static List<(int Start, int End)> Spans(string text)
    {
        var spans = new List<(int, int)>();
        if (!text.Contains("(AI")) return spans;

        var inCode = false;
        foreach (var (start, end) in Outline.LineSpans(text))
        {
            var line = text[start..end].TrimEnd();
            if (Fence().IsMatch(line)) inCode = !inCode;
            if (inCode || !line.Contains("(AI")) continue;

            if (Opening().Match(line) is { Success: true } opening)
            {
                var tag = opening.Groups["tag"];
                var taken = Taken().Match(line);
                if (tag.Value.Contains("내가")) spans.Add((start + tag.Index, start + tag.Index + tag.Length));
                else if (taken.Success)
                {
                    spans.Add((start + tag.Index, start + tag.Index + tag.Length));
                    spans.Add((start + taken.Index, start + line.Length));
                }
                else spans.Add((start + tag.Index, start + line.Length));
                continue;
            }
            foreach (Match match in TakenTag().Matches(line)) spans.Add((start + match.Index, start + match.Index + match.Length));
        }
        return spans;
    }
}
