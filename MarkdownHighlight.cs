using System.Text;
using System.Text.RegularExpressions;

namespace MdPad;

// 편집기의 마크다운 색 칠하기. 줄마다 제목·코드 블록·인용·목록 기호를 보고, 그 밖의 글에서 링크·굵게·기울임·인라인 코드를 찾는다.
// 완전한 마크다운 해석이 아니라 눈으로 구분하기 위한 것이다. macOS 앱도 같은 규칙이고 사례는 spec/highlight/markdown.json이다.
// 칠하는 차례대로 돌려주므로 겹치면 뒤의 것이 이긴다(인라인 코드가 마지막이다).
static class MarkdownHighlight
{
    public enum Kind { Heading1, Heading2, Heading3, Heading4, Heading5, Heading6, CodeBlock, Marker, Quote, Link, Url, Strong, Emphasis, Code }

    public readonly record struct Span(Kind Kind, int Start, int Length)
    {
        public int End => Start + Length;
    }

    static readonly Regex Heading = new(@"^ {0,3}(#{1,6})(?=[ \t]|$)");
    static readonly Regex Fence = new(@"^ {0,3}(`{3,}|~{3,})");
    static readonly Regex FenceEnd = new(@"^ {0,3}(`{3,}|~{3,})[ \t]*$");
    static readonly Regex Link = new(@"!?\[[^\]\n]*\](\([^)\n]*\))");
    static readonly Regex Strong = new(@"\*\*(?=\S).+?(?<=\S)\*\*|__(?=\S).+?(?<=\S)__");
    static readonly Regex Emphasis = new(@"(?<!\*)\*(?=[^\s*]).+?(?<=[^\s*])\*(?!\*)|(?<![\p{L}\p{N}_])_(?=[^\s_]).+?(?<=[^\s_])_(?![\p{L}\p{N}_])");

    public static List<Span> Spans(string text)
    {
        var spans = new List<Span>();
        (char Char, int Length)? openFence = null;
        var lineStart = 0;
        while (lineStart <= text.Length)
        {
            var newline = text.IndexOf('\n', lineStart);
            var next = newline < 0 ? text.Length + 1 : newline + 1;
            var end = newline < 0 ? text.Length : newline;
            if (end > lineStart && text[end - 1] == '\r') end--;
            Line(text, lineStart, end, ref openFence, spans);
            lineStart = next;
        }
        return spans;
    }

    static void Line(string text, int start, int end, ref (char Char, int Length)? openFence, List<Span> spans)
    {
        void Add(Kind kind, int from, int to)
        {
            if (to > from) spans.Add(new Span(kind, from, to - from));
        }
        var line = text[start..end];

        if (openFence is { } open)
        {
            if (FenceEnd.Match(line) is { Success: true } closing && closing.Groups[1].Value[0] == open.Char && closing.Groups[1].Length >= open.Length) openFence = null;
            Add(Kind.CodeBlock, start, end);
            return;
        }
        if (Fence.Match(line) is { Success: true } fence)
        {
            openFence = (fence.Groups[1].Value[0], fence.Groups[1].Length);
            Add(Kind.CodeBlock, start, end);
            return;
        }
        if (Heading.Match(line) is { Success: true } heading)
        {
            Add(Kind.Heading1 + heading.Groups[1].Length - 1, start, end);
            return;
        }

        // 인용 기호 >는 겹칠 수 있고, 그 안에 목록 기호와 체크박스가 올 수 있다.
        char? At(int i) => i < end ? text[i] : null;
        bool IsBlank(char? c) => c is null or ' ' or '\t';
        var at = start;
        for (var spaces = 0; spaces < 3 && At(at) == ' '; spaces++) at++;
        var quoted = false;
        while (At(at) == '>')
        {
            Add(Kind.Marker, at, at + 1);
            at++;
            if (At(at) == ' ') at++;
            quoted = true;
        }
        if (quoted) Add(Kind.Quote, at, end);

        var item = at;
        while (At(item) is ' ' or '\t') item++;
        if (At(item) is '-' or '*' or '+' && IsBlank(At(item + 1)))
        {
            Add(Kind.Marker, item, item + 1);
            at = item + 1;
        }
        else
        {
            var digits = item;
            while (At(digits) is >= '0' and <= '9' && digits - item < 9) digits++;
            if (digits > item && At(digits) is '.' or ')' && IsBlank(At(digits + 1)))
            {
                Add(Kind.Marker, item, digits + 1);
                at = digits + 1;
            }
        }
        if (at > item)
        {
            if (At(at) is ' ' or '\t') at++;
            if (At(at) == '[' && At(at + 1) is ' ' or 'x' or 'X' && At(at + 2) == ']' && IsBlank(At(at + 3)))
            {
                Add(Kind.Marker, at, at + 3);
                at += 3;
            }
        }

        Inline(text, at, end, spans);
    }

    static readonly Regex HeadingMark = new(@"^ {0,3}#{1,6}[ \t]+");

    // 숨길 꾸밈 기호 하나. Symbol이 있으면 숨기는 대신 그 글자를 그린다(제목의 단계 아이콘, 체크박스).
    public readonly record struct Mark(int Start, int End, string? Symbol = null);

    // 제목 단계마다의 아이콘. Doom의 org-superstar와 같은 차례이고, 앱에 넣은 글꼴에 없는 ✜ 대신 ◆를 쓴다.
    public static readonly string[] HeadingIcons = ["◉", "○", "✸", "✿", "✤", "◆"];

    // 체크박스 [ ]와 [x]를 그릴 기호. Doom의 ligatures +extra와 같다.
    public const string OpenCheckbox = "☐";
    public const string DoneCheckbox = "☑";

    // 커서가 없는 줄에서 숨길 꾸밈 기호의 자리(Doom의 markdown-hide-markup, Obsidian의 라이브 미리보기).
    // 제목의 #과 뒤 공백, 굵게·기울임의 별표와 밑줄, 인라인 코드의 백틱, 링크의 [ ]와 (주소)를 숨긴다.
    // 이미지(![...](...))는 숨기면 대체 글만 남아 헷갈리므로 여기서는 그대로 둔다. 그릴 수 있는 그림이면 InlineImages가 그 자리에 그림을 그린다.
    // 겹치는 자리는 합쳐 차례대로 돌려준다.
    public static List<Mark> Marks(string text, IReadOnlyList<Span> spans)
    {
        var marks = new List<Mark>();
        void Add(int from, int to, string? symbol = null)
        {
            if (to > from) marks.Add(new Mark(from, to, symbol));
        }

        for (var i = 0; i < spans.Count; i++)
        {
            var span = spans[i];
            switch (span.Kind)
            {
                case >= Kind.Heading1 and <= Kind.Heading6:
                    // 제목 글이 없으면 # 자체가 보이는 전부이므로 숨기지 않는다.
                    var mark = HeadingMark.Match(text, span.Start, span.Length);
                    if (mark.Success && mark.Index == span.Start && mark.Length < span.Length) Add(span.Start, span.Start + mark.Length, HeadingIcons[span.Kind - Kind.Heading1] + " ");
                    break;
                case Kind.Marker when span.Length == 3 && text[span.Start] == '[' && text[span.End - 1] == ']':
                    // 목록 기호 뒤의 체크박스만 Marker로 칠해지므로, [ ]가 Marker면 체크박스다.
                    Add(span.Start, span.End, text[span.Start + 1] == ' ' ? OpenCheckbox : DoneCheckbox);
                    break;
                case Kind.Strong:
                    Add(span.Start, span.Start + 2);
                    Add(span.End - 2, span.End);
                    break;
                case Kind.Emphasis:
                    Add(span.Start, span.Start + 1);
                    Add(span.End - 1, span.End);
                    break;
                case Kind.Code:
                    var ticks = 0;
                    while (ticks < span.Length && text[span.Start + ticks] == '`') ticks++;
                    if (ticks * 2 < span.Length)
                    {
                        Add(span.Start, span.Start + ticks);
                        Add(span.End - ticks, span.End);
                    }
                    break;
                case Kind.Link when text[span.Start] == '[' && i + 1 < spans.Count && spans[i + 1] is { Kind: Kind.Url } url && url.Start == span.End:
                    Add(span.Start, span.Start + 1);
                    Add(span.End - 1, url.End);
                    break;
            }
        }

        // 제목의 #은 줄 맨 앞에 혼자 있으므로 다른 기호와 합쳐지지 않는다.
        marks.Sort((a, b) => a.Start != b.Start ? a.Start.CompareTo(b.Start) : a.End.CompareTo(b.End));
        var merged = new List<Mark>();
        foreach (var mark in marks)
        {
            if (merged.Count > 0 && mark.Start <= merged[^1].End) merged[^1] = merged[^1] with { End = Math.Max(merged[^1].End, mark.End) };
            else merged.Add(mark);
        }
        return merged;
    }

    // 인라인 코드를 먼저 찾아 그 안은 가리고, 링크 주소도 가린 뒤 굵게와 기울임을 찾는다.
    static void Inline(string text, int start, int end, List<Span> spans)
    {
        if (end <= start) return;
        var masked = new StringBuilder(text, start, end - start, end - start);
        var codes = new List<(int Start, int End)>();
        for (var i = 0; i < masked.Length;)
        {
            if (masked[i] != '`')
            {
                i++;
                continue;
            }
            var run = i;
            while (run < masked.Length && masked[run] == '`') run++;
            var length = run - i;
            int? close = null;
            for (var j = run; j < masked.Length;)
            {
                if (masked[j] != '`')
                {
                    j++;
                    continue;
                }
                var k = j;
                while (k < masked.Length && masked[k] == '`') k++;
                if (k - j == length)
                {
                    close = k;
                    break;
                }
                j = k;
            }
            if (close is not { } closed)
            {
                i = run;
                continue;
            }
            codes.Add((i, closed));
            i = closed;
        }
        void Mask(int from, int to)
        {
            for (var i = from; i < to; i++) masked[i] = '\u0001';
        }
        foreach (var (from, to) in codes) Mask(from, to);

        var links = new List<Span>();
        foreach (Match match in Link.Matches(masked.ToString()))
        {
            var url = match.Groups[1];
            links.Add(new Span(Kind.Link, start + match.Index, url.Index - match.Index));
            links.Add(new Span(Kind.Url, start + url.Index, url.Length));
        }
        foreach (var span in links.Where(span => span.Kind == Kind.Url)) Mask(span.Start - start, span.End - start);
        spans.AddRange(links);

        var visible = masked.ToString();
        foreach (var (pattern, kind) in new[] { (Strong, Kind.Strong), (Emphasis, Kind.Emphasis) })
        {
            foreach (Match match in pattern.Matches(visible)) spans.Add(new Span(kind, start + match.Index, match.Length));
        }
        spans.AddRange(codes.Select(code => new Span(Kind.Code, start + code.Start, code.End - code.Start)));
    }
}
