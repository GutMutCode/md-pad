using Markdig;
using Markdig.Extensions.EmphasisExtras;
using Markdig.Extensions.Footnotes;
using Markdig.Extensions.Tables;
using Markdig.Renderers.Html;
using Markdig.Syntax;

namespace MdPad;

// 마크다운을 미리보기 HTML로 바꾼다. 미리보기가 커서를 따라갈 수 있도록 요소마다 원본 줄 번호(0부터)를 data-line으로 남긴다.
// macOS 앱(markdown-it)과 같은 HTML을 내야 하므로, 바꿀 때는 spec/preview.json의 사례도 함께 고친다.
static class PreviewHtml
{
    // GitHub에서도 보이는 확장 문법(알림 블록, 취소선, 각주, 표, 체크박스, 주소 자동 링크)에
    // 사용자가 고른 형광펜(==), 삽입(++), 정의 목록, 약어를 더한다.
    // CJK 옵션이 없으면 문장부호로 끝난 강조 뒤에 조사가 붙을 때(**"인용"**을) 별표가 그대로 보인다.
    static readonly MarkdownPipeline Pipeline = new MarkdownPipelineBuilder()
        .UseAlertBlocks()
        .UseAbbreviations()
        .UseDefinitionLists()
        .UseEmphasisExtras(EmphasisExtraOptions.Strikethrough | EmphasisExtraOptions.Marked | EmphasisExtraOptions.Inserted)
        .UseFootnotes()
        .UsePipeTables()
        .UseTaskLists()
        .UseAutoLinks()
        .UseCjkFriendlyEmphasis()
        .Build();

    public static string Render(string markdown)
    {
        var document = Markdown.Parse(markdown, Pipeline);

        // 아무도 가리키지 않는 각주만 있으면 빈 각주 칸이 가로줄로 남는다. GitHub과 macOS 앱처럼 그리지 않는다.
        foreach (var group in document.Descendants<FootnoteGroup>().Where(group => group.Count == 0).ToList()) group.Parent?.Remove(group);

        // 표는 칸마다 달지 않고 표와 줄(tr)에만 단다. macOS 앱도 그렇다.
        foreach (var block in document.Descendants<Block>().Where(block => block is not TableCell)) block.GetAttributes().AddProperty("data-line", block.Line.ToString());
        return document.ToHtml(Pipeline);
    }
}

// 미리보기에서 두 번 누른 자리를 원본의 글자 위치로 바꾼다. 미리보기는 블록마다 원본 줄을 알고(line, 다음 블록의 줄 end),
// 누른 자리 앞뒤의 보이는 글(before, after)을 보낸다. 원본에는 **, [](주소), ` 같은 표시가 섞여 있으므로 그 블록 안에서
// after의 앞부분을 찾고, 여럿이면 앞의 글이 before와 가장 많이 맞는 곳을 고른다. 찾지 못하면 그 줄의 글이 시작하는 곳이다.
// macOS 앱도 같은 규칙이고, 사례는 spec/functions/preview-jump.json이다.
static class PreviewJump
{
    const int KeyLength = 8;
    const string Markup = "*_`[]()~=+#>!|\\";

    public static int Caret(string text, int line, int end, string before, string after)
    {
        var from = LineStart(text, line);
        var to = end > line ? LineStart(text, end) : text.Length;
        var block = text[from..to];

        // 누른 글자부터 찾는다.
        for (var length = Math.Min(KeyLength, after.Length); length >= 1; length--)
        {
            var key = after[..length];
            if (key.All(IsSpace)) continue;
            if (Best(Occurrences(block, key), before, block) is { } at) return from + at;
        }

        // 블록 끝을 누르면 앞의 글로 찾고 그 뒤에 둔다.
        for (var length = Math.Min(KeyLength, before.Length); length >= 1; length--)
        {
            var key = before[^length..];
            if (key.All(IsSpace)) continue;
            if (Best(Occurrences(block, key).Select(at => at + length), before, block) is { } at) return from + at;
        }
        return from + ContentStart(block);
    }

    static int LineStart(string text, int line)
    {
        var i = 0;
        for (var remaining = line; remaining > 0; remaining--)
        {
            var newline = text.IndexOf('\n', i);
            if (newline < 0) return text.Length;
            i = newline + 1;
        }
        return i;
    }

    static bool IsSpace(char c) => c is ' ' or '\t' or '\n' or '\r' or ' ';

    static bool Same(char a, char b) => a == b || IsSpace(a) && IsSpace(b);

    static IEnumerable<int> Occurrences(string block, string key)
    {
        for (var at = 0; at + key.Length <= block.Length; at++)
        {
            var found = true;
            for (var k = 0; k < key.Length && found; k++) found = Same(block[at + k], key[k]);
            if (found) yield return at;
        }
    }

    // 앞의 글이 before와 가장 많이 맞는 곳. 같으면 앞의 것이다.
    static int? Best(IEnumerable<int> candidates, string head, string block)
    {
        int? found = null;
        var bestScore = -1;
        foreach (var at in candidates)
        {
            var score = MatchBefore(at, head, block);
            if (score > bestScore) (found, bestScore) = (at, score);
        }
        return found;
    }

    // 원본의 표시와 들여쓰기는 건너뛰고, 거꾸로 몇 글자가 맞는지 센다.
    static int MatchBefore(int at, string head, string block)
    {
        int i = at - 1, j = head.Length - 1, score = 0;
        while (i >= 0 && j >= 0)
        {
            if (Same(block[i], head[j]))
            {
                score++;
                i--;
                j--;
            }
            else if (Markup.Contains(block[i]) || IsSpace(block[i])) i--;
            else if (IsSpace(head[j])) j--;
            else break;
        }
        return score;
    }

    // 들여쓰기, 인용 >, 목록 기호(-, *, +, 1.), 체크박스, 제목 # 다음.
    static int ContentStart(string block)
    {
        var i = 0;
        void SkipSpaces()
        {
            while (i < block.Length && block[i] is ' ' or '\t') i++;
        }
        bool Skip(string marker)
        {
            if (i + marker.Length > block.Length || string.CompareOrdinal(block, i, marker, 0, marker.Length) != 0) return false;
            i += marker.Length;
            return true;
        }

        SkipSpaces();
        while (Skip("> ") || Skip(">")) SkipSpaces();
        if (Skip("- ") || Skip("* ") || Skip("+ ")) SkipSpaces();
        else
        {
            var digits = i;
            while (i < block.Length && char.IsAsciiDigit(block[i])) i++;
            if (i > digits && (Skip(". ") || Skip(") "))) SkipSpaces();
            else i = digits;
        }
        if (Skip("[ ] ") || Skip("[x] ") || Skip("[X] ")) SkipSpaces();
        var hashes = i;
        while (i < block.Length && block[i] == '#') i++;
        if (i > hashes && Skip(" ")) SkipSpaces();
        else i = hashes;
        return i;
    }
}
