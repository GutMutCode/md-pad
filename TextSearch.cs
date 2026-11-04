using System.Windows;
using System.Windows.Media;
using ICSharpCode.AvalonEdit.Document;
using ICSharpCode.AvalonEdit.Rendering;

namespace MdPad;

// 글자 그대로 찾기. 대문자를 쓰지 않으면 대소문자를 구분하지 않는다. 정규식은 쓰지 않으므로 ** 같은 마크다운 기호도 그대로 찾는다.
static class TextSearch
{
    public static StringComparison ComparisonFor(string query) =>
        query.Any(char.IsUpper) ? StringComparison.Ordinal : StringComparison.OrdinalIgnoreCase;

    public static List<int> FindAll(string text, string query, bool wholeWord = false, StringComparison? comparison = null)
    {
        var found = new List<int>();
        if (query.Length == 0) return found;

        var compare = comparison ?? ComparisonFor(query);
        for (var i = text.IndexOf(query, compare); i >= 0; i = i + query.Length <= text.Length ? text.IndexOf(query, i + query.Length, compare) : -1)
        {
            if (!wholeWord || IsWholeWord(text, i, query.Length)) found.Add(i);
        }
        return found;
    }

    // 앞뒤가 같은 단어로 이어지지 않는가. *와 #이 찾는 범위다.
    public static bool IsWholeWord(string text, int start, int length)
    {
        var end = start + length;
        return (start == 0 || !IsWordChar(text[start - 1]) || !IsWordChar(text[start]))
            && (end >= text.Length || !IsWordChar(text[end]) || !IsWordChar(text[end - 1]));
    }

    static bool IsWordChar(char c) => char.IsLetterOrDigit(c) || c == '_';

    // from 다음의 일치(뒤로면 앞의 일치). 끝까지 없으면 처음부터 다시 찾고 wrapped를 알린다. 없으면 -1.
    public static int Next(string text, string query, int from, bool forward, bool wholeWord, out bool wrapped)
    {
        wrapped = false;
        var all = FindAll(text, query, wholeWord);
        if (all.Count == 0) return -1;

        if (forward)
        {
            foreach (var index in all)
            {
                if (index > from) return index;
            }
            wrapped = true;
            return all[0];
        }

        for (var i = all.Count - 1; i >= 0; i--)
        {
            if (all[i] < from) return all[i];
        }
        wrapped = true;
        return all[^1];
    }
}

// 찾은 글자를 편집기 배경에 표시한다. 보이는 줄만 계산한다.
sealed class SearchHighlighter : IBackgroundRenderer
{
    // 색 테마가 바꾼다.
    public Brush MatchBrush { get; set; } = Freeze(new SolidColorBrush(Color.FromArgb(0x70, 0xFF, 0xD5, 0x4F)));
    public Brush CurrentBrush { get; set; } = Freeze(new SolidColorBrush(Color.FromArgb(0xB0, 0xFF, 0x9F, 0x1C)));

    public string? Query { get; set; }

    public bool WholeWord { get; set; }

    // 문서 기준의 지금 일치 위치. 더 진하게 그린다.
    public int Current { get; set; } = -1;

    // 구역만 보기 중에는 보이는 범위만 표시한다.
    public (int Start, int End)? Limit { get; set; }

    public KnownLayer Layer => KnownLayer.Selection;

    static Brush Freeze(Brush brush)
    {
        brush.Freeze();
        return brush;
    }

    public void Draw(TextView textView, DrawingContext drawingContext)
    {
        if (string.IsNullOrEmpty(Query) || !textView.VisualLinesValid || textView.Document is null) return;

        var lines = textView.VisualLines;
        if (lines.Count == 0) return;

        var start = lines[0].FirstDocumentLine.Offset;
        var end = lines[^1].LastDocumentLine.EndOffset;
        var text = textView.Document.GetText(start, end - start);
        foreach (var index in TextSearch.FindAll(text, Query, WholeWord))
        {
            var offset = start + index;
            if (Limit is { } limit && (offset < limit.Start || offset + Query.Length > limit.End)) continue;

            var segment = new TextSegment { StartOffset = offset, Length = Query.Length };
            var brush = offset == Current ? CurrentBrush : MatchBrush;
            foreach (var rect in BackgroundGeometryBuilder.GetRectsForSegment(textView, segment))
            {
                drawingContext.DrawRoundedRectangle(brush, null, new Rect(rect.Location, new Size(Math.Max(rect.Width, 2), rect.Height)), 2, 2);
            }
        }
    }
}
