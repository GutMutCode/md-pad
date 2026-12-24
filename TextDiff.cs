using System.Text.RegularExpressions;

namespace MdPad;

// 두 글에서 서로 다른 자리. 줄을 먼저 맞추고, 바뀐 줄 안에서는 단어까지 맞춘다. 공백만 다른 곳은 알리지 않는다.
static partial class TextDiff
{
    // 이보다 크면 하나하나 맞추지 않고 모두 바뀐 것으로 본다. 화면이 멈추지 않게 한다.
    const int MaxCells = 4_000_000;

    // 바뀐 줄에서 같은 글자가 이보다 적으면 새로 쓴 것으로 보고 통째로 알린다. 우연히 같은 단어만 비면 읽기 어렵다.
    const double MinShared = 0.3;

    [GeneratedRegex(@"[\p{L}\p{N}_]+|\s+|[^\p{L}\p{N}_\s]")]
    private static partial Regex Token();

    readonly record struct Piece(int Start, string Text)
    {
        public int End => Start + Text.Length;
    }

    public static (List<(int Start, int Length)> First, List<(int Start, int Length)> Second) Changes(string first, string second)
    {
        var inFirst = new List<(int, int)>();
        var inSecond = new List<(int, int)>();
        foreach (var (a, b) in Hunks(Lines(first), Lines(second)))
        {
            var wordsA = Tokens(a);
            var wordsB = Tokens(b);
            var hunks = Hunks(wordsA, wordsB);
            var changed = hunks.Sum(hunk => Size(hunk.First) + Size(hunk.Second));
            var total = Size(wordsA) + Size(wordsB);
            if (total == 0) continue;
            if (total - changed < total * MinShared) hunks = [(wordsA, wordsB)];
            foreach (var (x, y) in hunks)
            {
                Mark(first, x, inFirst);
                Mark(second, y, inSecond);
            }
        }
        return (inFirst, inSecond);
    }

    static List<Piece> Lines(string text) =>
        Outline.LineSpans(text).Select(span => new Piece(span.Start, text[span.Start..span.End].TrimEnd())).ToList();

    static List<Piece> Tokens(List<Piece> lines) =>
        lines.SelectMany(line => Token().Matches(line.Text).Select(match => new Piece(line.Start + match.Index, match.Value))).ToList();

    static int Size(List<Piece> pieces) => pieces.Where(piece => !string.IsNullOrWhiteSpace(piece.Text)).Sum(piece => piece.Text.Length);

    // 이어진 조각은 한 자리로 묶는다. 사이에 공백만 있으면 이어진 것이다.
    static void Mark(string text, List<Piece> pieces, List<(int Start, int Length)> marks)
    {
        foreach (var piece in pieces.Where(piece => !string.IsNullOrWhiteSpace(piece.Text)))
        {
            if (marks.Count > 0 && marks[^1] is var last && last.Start + last.Length is var end && end <= piece.Start
                && !text.AsSpan(end, piece.Start - end).ContainsAnyExcept(' ', '\t'))
                marks[^1] = (last.Start, piece.End - last.Start);
            else marks.Add((piece.Start, piece.Text.Length));
        }
    }

    // 가장 긴 공통 부분을 맞추고, 그 사이의 다른 조각들을 묶어 차례대로 돌려준다.
    static List<(List<Piece> First, List<Piece> Second)> Hunks(List<Piece> a, List<Piece> b)
    {
        var top = 0;
        while (top < a.Count && top < b.Count && a[top].Text == b[top].Text) top++;
        var (endA, endB) = (a.Count, b.Count);
        while (endA > top && endB > top && a[endA - 1].Text == b[endB - 1].Text) (endA, endB) = (endA - 1, endB - 1);

        var (rows, columns) = (endA - top, endB - top);
        if (rows == 0 && columns == 0) return [];
        if (rows == 0 || columns == 0 || (long)rows * columns > MaxCells) return [(a[top..endA], b[top..endB])];

        var shared = new int[rows + 1, columns + 1];
        for (var i = rows - 1; i >= 0; i--)
        {
            for (var j = columns - 1; j >= 0; j--)
                shared[i, j] = a[top + i].Text == b[top + j].Text ? shared[i + 1, j + 1] + 1 : Math.Max(shared[i + 1, j], shared[i, j + 1]);
        }

        var hunks = new List<(List<Piece>, List<Piece>)>();
        var (first, second) = (new List<Piece>(), new List<Piece>());
        void Close()
        {
            if (first.Count + second.Count > 0) hunks.Add((first, second));
            (first, second) = ([], []);
        }
        var (x, y) = (0, 0);
        while (x < rows || y < columns)
        {
            if (x < rows && y < columns && a[top + x].Text == b[top + y].Text)
            {
                Close();
                x++;
                y++;
            }
            else if (y >= columns || x < rows && shared[x + 1, y] >= shared[x, y + 1]) first.Add(a[top + x++]);
            else second.Add(b[top + y++]);
        }
        Close();
        return hunks;
    }
}
