using System.Windows.Media;
using ICSharpCode.AvalonEdit.Document;
using ICSharpCode.AvalonEdit.Rendering;

namespace MdPad;

// 편집기의 마크다운 색 칠하기(MarkdownHighlight)를 AvalonEdit에 그린다. 글이 바뀌면 Update로 다시 찾고, 줄을 그릴 때 그 줄의 것만 칠한다.
// 글에 넣지 않고 화면에만 칠하므로 저장과 실행 취소에 들어가지 않는다.
sealed class MarkdownColorizer : DocumentColorizingTransformer
{
    // 칠할 것은 모두 한 줄 안에 있으므로 줄의 시작 위치로 묶어 둔다.
    Dictionary<int, List<MarkdownHighlight.Span>> _byLine = [];
    Dictionary<MarkdownHighlight.Kind, Brush> _brushes = [];

    public void SetTheme(Theme theme) =>
        _brushes = Enum.GetValues<MarkdownHighlight.Kind>().ToDictionary(kind => kind, kind => (Brush)theme.Brush(ThemeKey(kind)));

    static string ThemeKey(MarkdownHighlight.Kind kind) => kind switch
    {
        MarkdownHighlight.Kind.CodeBlock or MarkdownHighlight.Kind.Code => "code",
        _ => char.ToLowerInvariant(kind.ToString()[0]) + kind.ToString()[1..],
    };

    public void Update(string text)
    {
        var byLine = new Dictionary<int, List<MarkdownHighlight.Span>>();
        foreach (var span in MarkdownHighlight.Spans(text))
        {
            var lineStart = span.Start == 0 ? 0 : text.LastIndexOf('\n', span.Start - 1) + 1;
            if (!byLine.TryGetValue(lineStart, out var spans)) byLine[lineStart] = spans = [];
            spans.Add(span);
        }
        _byLine = byLine;
    }

    // 칠하는 차례대로 칠하므로 겹치면 뒤의 것이 이긴다.
    protected override void ColorizeLine(DocumentLine line)
    {
        if (!_byLine.TryGetValue(line.Offset, out var spans)) return;

        foreach (var span in spans)
        {
            if (!_brushes.TryGetValue(span.Kind, out var brush)) continue;
            var start = Math.Max(span.Start, line.Offset);
            var end = Math.Min(span.End, line.EndOffset);
            if (end > start) ChangeLinePart(start, end, element => element.TextRunProperties.SetForegroundBrush(brush));
        }
    }
}
