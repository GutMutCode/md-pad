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
