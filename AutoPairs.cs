namespace MdPad;

// 짝 글자: 여는 글자를 치면 닫는 글자를 붙이고, 닫는 글자를 다시 치면 건너뛰고, 빈 짝은 함께 지운다.
// Doom Emacs가 마크다운 파일에서 쓰는 smartparens 규칙을 옮겼다. 다른 점은 닫는 *다:
// Doom은 닫는 *를 건너뛰지 않아 *글*|*처럼 별이 남고, *가 **를 한 번에 건너뛰어 **글**을 끝까지 치면 별이 남는다.
// 여기서는 *도 다른 짝처럼 한 글자씩 건너뛴다.
static class AutoPairs
{
    // [Start, Start + Length)를 Text로 바꾸고, Caret부터 Selected 글자를 고른다.
    public readonly record struct Edit(int Start, int Length, string Text, int Caret, int Selected = 0);

    // 빈 짝을 알아보는 순서. 긴 것부터 맞춘다. Doom은 **를 짝으로 두지 않으므로 **|**는 *|* 두 겹이다.
    static readonly (string Open, string Close)[] Pairs =
        [("```", "```"), ("<!--", "-->"), ("(", ")"), ("[", "]"), ("{", "}"), ("\"", "\""), ("'", "'"), ("`", "`"), ("*", "*"), ("_", "_")];

    const string Brackets = "([{";
    const string Closers = ")]}";
    // 여는 글자와 닫는 글자가 같은 짝.
    const string Quotes = "\"'`*_";
    // 고른 글을 감싸는 글자. Doom의 *는 감싸지 않는다.
    const string Wrappers = "([{)]}\"'`_";

    // 짝 글자 규칙이 보는 글자. 나머지는 글을 읽지 않고 그대로 넣는다.
    public static bool Handles(char c) => "([{)]}\"'`*_ \n-".Contains(c);

    public static Edit? Type(string text, int caret, int selected, char c, string newline = "\n")
    {
        if (selected > 0) return Wrap(text, caret, selected, c);

        var prev = caret > 0 ? text[caret - 1] : '\0';
        var next = caret < text.Length ? text[caret] : '\0';
        var empty = EmptyPair(text, caret, caret);

        // 빈 *|* 안에서 *를 한 번 더 치면 굵게 쓰는 **|**가 된다.
        if (c == '*' && empty == "*") return new(caret, 0, "**", caret + 1);

        // 빈 짝 안의 Space: *|*는 목록 기호가 되고, 괄호와 주석은 양쪽에 공백을 둔다. 마크다운의 [는 그대로다.
        if (c == ' ' && empty == "*") return new(caret, 1, " ", caret + 1);
        if (c == ' ' && empty is "(" or "{" or "<!--") return new(caret, 0, "  ", caret + 1);

        // 빈 괄호와 코드 블록 안의 Enter는 닫는 글자를 다음 줄로 내린다.
        if (c == '\n' && empty is "(" or "[" or "{" or "```")
        {
            var indent = Indent(text, caret);
            return new(caret, 0, newline + indent + newline + indent, caret + newline.Length + indent.Length);
        }

        if (Skips(text, caret, c)) return new(caret, 0, "", caret + 1);

        var bracket = Brackets.IndexOf(c);
        if (bracket >= 0)
        {
            // 단어나 같은 괄호 앞에서는 닫지 않는다. :( 같은 이모티콘도 그대로 둔다.
            if (IsWord(next) || next == c || (c == '(' && (Before(text, caret, ":") || Before(text, caret, ":-")))) return null;
            return new(caret, 0, $"{c}{Closers[bracket]}", caret + 1);
        }

        if (c == '`' && Before(text, caret, "``")) return new(caret, 0, "````", caret + 1);
        if (c == '-' && Before(text, caret, "<!-") && !IsWord(next) && !At(text, caret, "<!--")) return new(caret, 0, "--->", caret + 1);

        var pairs = c switch
        {
            // 따옴표는 단어에 붙어 있으면 닫지 않는다. it's의 '도 그렇다.
            '"' or '\'' => !IsWord(prev) && !IsWord(next) && next != c,
            '`' => !IsWord(next) && next != c,
            // *와 _는 단어 뒤에서는 곱셈이나 이름 속의 글자다.
            '*' or '_' => !IsWord(prev),
            _ => false,
        };
        return pairs ? new(caret, 0, $"{c}{c}", caret + 1) : null;
    }

    // 빈 짝은 함께 지우고, 괄호 안쪽 양쪽의 같은 수의 공백은 하나씩 지우고, 짝 사이의 빈 줄은 짝을 한 줄로 붙인다.
    public static Edit? Backspace(string text, int caret, int selected)
    {
        if (selected > 0 || caret == 0) return null;

        if (EmptyPair(text, caret, caret) is { } empty)
            return new(caret - empty.Length, empty.Length + CloseOf(empty).Length, "", caret - empty.Length);

        var before = 0;
        while (caret - before > 0 && text[caret - before - 1] == ' ') before++;
        var after = 0;
        while (caret + after < text.Length && text[caret + after] == ' ') after++;
        if (before > 0 && before == after && EmptyPair(text, caret - before, caret + after) is "(" or "[" or "{" or "<!--")
            return new(caret - 1, 2, "", caret - 1);

        var lineBefore = Before(text, caret, "\r\n") ? 2 : Before(text, caret, "\n") ? 1 : 0;
        var lineAfter = At(text, caret, "\r\n") ? 2 : At(text, caret, "\n") ? 1 : 0;
        if (lineBefore > 0 && lineAfter > 0 && EmptyPair(text, caret - lineBefore, caret + lineAfter) is { } pair)
        {
            var start = caret - lineBefore - pair.Length;
            var close = CloseOf(pair);
            return new(start, pair.Length + lineBefore + lineAfter + close.Length, pair + close, start + pair.Length);
        }
        return null;
    }

    // Vim의 .이 되풀이할 글. 입력 모드에서 친 글에 열린 채인 짝이 있으면, 그 뒤에 붙여 둔 닫는 글자까지 함께 되풀이한다.
    public static string PendingClosers(string inserted, string after)
    {
        var open = new Stack<string>();
        for (var i = 0; i < inserted.Length; i++)
        {
            var c = inserted[i];
            var bracket = Brackets.IndexOf(c);
            if (At(inserted, i, "```"))
            {
                Toggle(open, "```");
                i += 2;
            }
            else if (At(inserted, i, "<!--"))
            {
                open.Push("-->");
                i += 3;
            }
            else if (At(inserted, i, "-->") && Top(open) == "-->")
            {
                open.Pop();
                i += 2;
            }
            else if (bracket >= 0) open.Push(Closers[bracket].ToString());
            else if (Closers.Contains(c) && Top(open) == c.ToString()) open.Pop();
            else if (Quotes.Contains(c) && IsDelimiter(inserted, i))
            {
                // **처럼 이어진 글자는 함께 열거나 함께 닫는다.
                var run = 1;
                while (i + run < inserted.Length && inserted[i + run] == c) run++;
                var closes = Top(open) == c.ToString();
                for (var k = 0; k < run; k++)
                {
                    if (!closes) open.Push(c.ToString());
                    else if (Top(open) == c.ToString()) open.Pop();
                }
                i += run - 1;
            }
        }

        // 안쪽 짝부터 닫는다. 지우거나 건너뛰지 않고 그대로 남아 있는 만큼만 되풀이한다.
        var closers = string.Concat(open);
        var n = 0;
        while (n < closers.Length && n < after.Length && after[n] == closers[n]) n++;
        return closers[..n];
    }

    // 고른 글을 짝으로 감싸고, 감싼 글 전체를 고른 채로 둔다. 닫는 글자로도 감싼다.
    static Edit? Wrap(string text, int start, int length, char c)
    {
        if (!Wrappers.Contains(c)) return null;

        var closer = Closers.IndexOf(c);
        var open = closer >= 0 ? Brackets[closer].ToString() : c.ToString();
        return new(start, length, open + text.Substring(start, length) + CloseOf(open), start, length + 2);
    }

    // 바로 뒤의 닫는 글자를 다시 치면 건너뛴다. 괄호는 앞에서 열려 있을 때다.
    // 같은 글자 짝은 이 줄에서 열려 있을 때인데, **굵게|**처럼 두 겹으로 열렸으면 글 바로 뒤에서만이다.
    static bool Skips(string text, int caret, char c)
    {
        if (caret >= text.Length || text[caret] != c) return false;

        var closer = Closers.IndexOf(c);
        if (closer >= 0) return IsOpen(text, caret, Brackets[closer], c);
        if (!Quotes.Contains(c)) return false;

        var before = Count(text, LineStart(text, caret), caret, c);
        if (before % 2 == 1) return true;
        return before >= 2 && At(text, caret, $"{c}{c}") && !char.IsWhiteSpace(text[caret - 1]);
    }

    static bool IsOpen(string text, int caret, char open, char close)
    {
        var depth = 0;
        for (var i = caret - 1; i >= 0; i--)
        {
            if (text[i] == close) depth++;
            else if (text[i] == open && depth-- == 0) return true;
        }
        return false;
    }

    // start 앞에서 열고 end에서 닫는 짝의 여는 글자. 같은 글자 짝은 start 앞의 글자가 이 줄에서 여는 쪽일 때만이다.
    // 그래서 "a"|"b"와 **굵게*|*는 빈 짝이 아니다. 단어 바로 뒤의 글자는 닫는 쪽이다.
    static string? EmptyPair(string text, int start, int end)
    {
        foreach (var (open, close) in Pairs)
        {
            if (!Before(text, start, open) || !At(text, end, close)) continue;
            if (!Quotes.Contains(open[0])) return open;

            var c = open[0];
            var run = start;
            while (run > 0 && text[run - 1] == c) run--;
            if (Count(text, LineStart(text, run), run, c) % 2 == 0 && !(run > 0 && IsWord(text[run - 1]))) return open;
        }
        return null;
    }

    static string CloseOf(string open) => Pairs.First(p => p.Open == open).Close;

    // 짝을 이루는 c의 수.
    static int Count(string text, int start, int end, char c)
    {
        var count = 0;
        for (var i = start; i < end; i++)
        {
            if (text[i] == c && IsDelimiter(text, i)) count++;
        }
        return count;
    }

    // 짝을 이루는 글자인가. 단어 속의 글자(it's의 ', snake_case의 _)와 줄 맨 앞의 목록 기호 *는 아니다.
    static bool IsDelimiter(string text, int i)
    {
        var prev = i > 0 ? text[i - 1] : '\0';
        var next = i + 1 < text.Length ? text[i + 1] : '\0';
        if (IsWord(prev) && IsWord(next)) return false;
        return !(text[i] == '*' && i == LineStart(text, i) && next == ' ');
    }

    static void Toggle(Stack<string> open, string close)
    {
        if (Top(open) == close) open.Pop();
        else open.Push(close);
    }

    static string? Top(Stack<string> open) => open.Count > 0 ? open.Peek() : null;

    static bool Before(string text, int end, string s) =>
        end >= s.Length && string.CompareOrdinal(text, end - s.Length, s, 0, s.Length) == 0;

    static bool At(string text, int start, string s) =>
        start >= 0 && start + s.Length <= text.Length && string.CompareOrdinal(text, start, s, 0, s.Length) == 0;

    static int LineStart(string text, int i) => i == 0 ? 0 : text.LastIndexOf('\n', i - 1) + 1;

    static string Indent(string text, int caret)
    {
        var start = LineStart(text, caret);
        var end = start;
        while (end < caret && text[end] is ' ' or '\t') end++;
        return text[start..end];
    }

    static bool IsWord(char c) => char.IsLetterOrDigit(c) || c == '_';
}
