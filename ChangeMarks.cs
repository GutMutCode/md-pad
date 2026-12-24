using System.Windows.Media;
using ICSharpCode.AvalonEdit.Document;
using ICSharpCode.AvalonEdit.Rendering;

namespace MdPad;

// 버전을 나란히 놓고 볼 때 서로 다른 글자의 바탕을 칠한다. 화면에만 그린다.
sealed class ChangeMarks : IBackgroundRenderer
{
    readonly TextView _view;
    List<(int Start, int Length)> _changes = [];

    public ChangeMarks(TextView view)
    {
        _view = view;
        view.BackgroundRenderers.Add(this);
    }

    public Brush Brush { get; set; } = Brushes.Khaki;

    public KnownLayer Layer => KnownLayer.Background;

    public void Show(List<(int Start, int Length)> changes)
    {
        if (changes.SequenceEqual(_changes)) return;
        _changes = changes;
        _view.InvalidateLayer(Layer);
    }

    public void Draw(TextView textView, DrawingContext drawingContext)
    {
        if (_changes.Count == 0 || !textView.VisualLinesValid || textView.Document is not { } document || textView.VisualLines.Count == 0) return;

        var from = textView.VisualLines[0].FirstDocumentLine.Offset;
        var to = textView.VisualLines[^1].LastDocumentLine.EndOffset;
        foreach (var (start, length) in _changes)
        {
            // 글을 고친 직후에는 아직 다시 맞추지 않아 글의 끝을 넘을 수 있다.
            if (start > to || start + length < from || start + length > document.TextLength) continue;
            foreach (var rect in BackgroundGeometryBuilder.GetRectsForSegment(textView, new TextSegment { StartOffset = start, Length = length }))
                drawingContext.DrawRectangle(Brush, null, rect);
        }
    }
}
