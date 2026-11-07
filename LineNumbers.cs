using System.Globalization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using ICSharpCode.AvalonEdit.Document;
using ICSharpCode.AvalonEdit.Editing;
using ICSharpCode.AvalonEdit.Folding;
using ICSharpCode.AvalonEdit.Rendering;

namespace MdPad;

// Vim의 number와 relativenumber. 줄은 1부터 센다.
// 상대 줄 번호는 접혀서 숨은 줄을 세지 않는다. 접힌 구역은 j 한 번에 넘어가므로 5j가 '5'라고 적힌 줄로 간다.
static class LineNumbering
{
    // 줄 번호 칸에 쓸 글. 둘 다 켜면 커서 줄만 진짜 번호이고 나머지는 거리다. 상대 줄 번호만 켜면 커서 줄은 0이다.
    public static string Label(int line, int caretLine, int distance, bool number, bool relative)
    {
        if (line == caretLine) return number ? line.ToString(CultureInfo.InvariantCulture) : relative ? "0" : "";
        if (relative) return distance.ToString(CultureInfo.InvariantCulture);
        return number ? line.ToString(CultureInfo.InvariantCulture) : "";
    }

    // 두 줄 사이를 j로 몇 번 가야 하는지. hidden은 숨은 줄의 범위 [시작, 끝)이고, 두 줄은 보이는 줄이다.
    public static int Distance(RangeSet hidden, int from, int to)
    {
        var (low, high) = from < to ? (from, to) : (to, from);
        var skipped = 0;
        foreach (var (start, end) in hidden.Ranges)
        {
            if (start >= high) break;
            skipped += Math.Max(0, Math.Min(end, high) - Math.Max(start, low + 1));
        }
        return high - low - skipped;
    }

    // 숨은 줄에 있는 커서는 그 줄을 덮은 접힌 제목 줄에 있는 것으로 센다.
    public static int VisibleLine(RangeSet hidden, int line)
    {
        foreach (var (start, end) in hidden.Ranges)
        {
            if (start > line) break;
            if (line < end) return start - 1;
        }
        return line;
    }

    // 번호 칸에 둘 자리 수. 문서가 짧아도 두 자리는 둔다.
    public static int Digits(int lines) => Math.Max(2, lines.ToString(CultureInfo.InvariantCulture).Length);
}

// 편집기 왼쪽의 줄 번호 칸. 커서 줄은 글자색, 나머지는 흐린 색이다.
sealed class LineNumberMargin : AbstractMargin
{
    const double Gap = 14;

    readonly Func<int> _caret;
    readonly Func<int> _base;
    int _digits;
    int _caretLine = -1;

    // caret과 baseOffset은 문서 전체에서의 위치다. 구역만 보기 중에는 그 구역의 첫 줄이 1이다.
    public LineNumberMargin(Func<int> caret, Func<int> baseOffset)
    {
        _caret = caret;
        _base = baseOffset;
    }

    public bool Number { get; private set; }

    public bool Relative { get; private set; }

    public Brush LineBrush { get; set; } = Brushes.Gray;

    public Brush CaretLineBrush { get; set; } = Brushes.Black;

    public void Set(bool number, bool relative)
    {
        Number = number;
        Relative = relative;
        Visibility = number || relative ? Visibility.Visible : Visibility.Collapsed;
        InvalidateMeasure();
        InvalidateVisual();
    }

    // 커서가 다른 줄로 가면 다시 그린다. 상대 줄 번호는 모든 줄이 바뀐다.
    public void CaretMoved()
    {
        if (Visibility != Visibility.Visible || Document is not { } document) return;
        var line = document.GetLineByOffset(Math.Min(_caret(), document.TextLength)).LineNumber;
        if (line != _caretLine) InvalidateVisual();
    }

    protected override void OnTextViewChanged(TextView? oldTextView, TextView? newTextView)
    {
        if (oldTextView is not null) oldTextView.VisualLinesChanged -= OnVisualLinesChanged;
        base.OnTextViewChanged(oldTextView, newTextView);
        if (newTextView is not null) newTextView.VisualLinesChanged += OnVisualLinesChanged;
        InvalidateMeasure();
    }

    protected override void OnDocumentChanged(TextDocument? oldDocument, TextDocument? newDocument)
    {
        if (oldDocument is not null) oldDocument.TextChanged -= OnTextChanged;
        base.OnDocumentChanged(oldDocument, newDocument);
        if (newDocument is not null) newDocument.TextChanged += OnTextChanged;
        InvalidateMeasure();
    }

    void OnVisualLinesChanged(object? sender, EventArgs e) => InvalidateVisual();

    void OnTextChanged(object? sender, EventArgs e)
    {
        if (Document is { } document && LineNumbering.Digits(document.LineCount) != _digits) InvalidateMeasure();
    }

    protected override void OnPropertyChanged(DependencyPropertyChangedEventArgs e)
    {
        base.OnPropertyChanged(e);
        if (e.Property == TextBlock.FontSizeProperty || e.Property == TextBlock.FontFamilyProperty) InvalidateMeasure();
    }

    FormattedText Format(string text, Brush brush) => new(
        text, CultureInfo.CurrentCulture, FlowDirection.LeftToRight,
        new Typeface((FontFamily)GetValue(TextBlock.FontFamilyProperty), FontStyles.Normal, FontWeights.Normal, FontStretches.Normal),
        (double)GetValue(TextBlock.FontSizeProperty), brush, VisualTreeHelper.GetDpi(this).PixelsPerDip);

    protected override Size MeasureOverride(Size availableSize)
    {
        if (Visibility != Visibility.Visible) return new Size(0, 0);
        _digits = LineNumbering.Digits(Document?.LineCount ?? 1);
        return new Size(Format(new string('9', _digits), LineBrush).WidthIncludingTrailingWhitespace + Gap, 0);
    }

    protected override void OnRender(DrawingContext drawingContext)
    {
        if (TextView is not { VisualLinesValid: true } view || Document is not { } document) return;

        var baseLine = document.GetLineByOffset(Math.Min(_base(), document.TextLength)).LineNumber - 1;
        var hidden = HiddenLines(view, document);
        var caretLine = LineNumbering.VisibleLine(hidden, document.GetLineByOffset(Math.Min(_caret(), document.TextLength)).LineNumber);
        _caretLine = caretLine;

        foreach (var visual in view.VisualLines)
        {
            var line = visual.FirstDocumentLine.LineNumber;
            var label = LineNumbering.Label(line - baseLine, caretLine - baseLine, LineNumbering.Distance(hidden, line, caretLine), Number, Relative);
            var text = Format(label, line == caretLine ? CaretLineBrush : LineBrush);
            var y = visual.GetTextLineVisualYPosition(visual.TextLines[0], VisualYPosition.TextTop) - view.VerticalOffset;
            drawingContext.DrawText(text, new Point(RenderSize.Width - Gap / 2 - text.Width, y));
        }
    }

    // 접힌 곳마다 제목 줄 아래부터 끝 줄까지 숨는다. AvalonEdit의 FoldingSection과 같다.
    public static RangeSet HiddenLines(TextView view, TextDocument document)
    {
        if (view.GetService(typeof(FoldingManager)) is not FoldingManager folds) return new RangeSet([]);
        return new RangeSet(folds.AllFoldings
            .Where(fold => fold.IsFolded)
            .Select(fold => (document.GetLineByOffset(fold.StartOffset).LineNumber + 1, document.GetLineByOffset(fold.EndOffset).LineNumber + 1)));
    }
}
