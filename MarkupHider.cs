using System.Windows;
using System.Windows.Documents;
using System.Windows.Input;
using System.Windows.Media.TextFormatting;
using System.Windows.Threading;
using ICSharpCode.AvalonEdit.Document;
using ICSharpCode.AvalonEdit.Editing;
using ICSharpCode.AvalonEdit.Rendering;

namespace MdPad;

// 커서가 없는 줄에서 마크다운 꾸밈 기호(MarkdownHighlight.Marks)를 숨기고, 제목의 #은 단계 아이콘으로 바꿔 그린다.
// Doom의 markdown-hide-markup, org-superstar, org-appear처럼 커서가 들어온 줄은 기호를 다시 보여 주므로,
// 고칠 때는 늘 원래 글자를 본다.
// 화면에만 숨기므로 파일과 실행 취소, Vim의 글자 세기는 그대로다.
sealed class MarkupHider : VisualLineElementGenerator
{
    readonly TextArea _area;
    List<MarkdownHighlight.Mark> _marks = [];
    bool _enabled;

    // 기호를 보여 주는 줄. 보통은 커서 줄이지만, 마우스를 누르고 있는 동안에는 바꾸지 않는다.
    // 누르자마자 기호가 나타나면 글이 밀려서, 놓기 전에 마우스 아래의 글자가 바뀌어 선택이 생긴다.
    int _shownLine;

    public MarkupHider(TextArea area)
    {
        _area = area;
        area.TextView.ElementGenerators.Add(this);
        area.Caret.PositionChanged += (_, _) =>
        {
            if (Mouse.LeftButton != MouseButtonState.Pressed) ShowCaretLine();
        };
        area.AddHandler(UIElement.MouseLeftButtonUpEvent, new MouseButtonEventHandler((_, _) =>
            area.Dispatcher.BeginInvoke(DispatcherPriority.Input, new Action(ShowCaretLine))), handledEventsToo: true);
    }

    public bool Enabled
    {
        get => _enabled;
        set
        {
            if (_enabled == value) return;
            _enabled = value;
            _shownLine = _area.Caret.Line;
            _area.TextView.Redraw();
        }
    }

    // 글이 바뀔 때마다 색 칠하기와 같은 결과로 다시 받는다.
    public void Update(string text, IReadOnlyList<MarkdownHighlight.Span> spans) => _marks = MarkdownHighlight.Marks(text, spans);

    // 커서가 줄을 옮기면 떠난 줄은 숨기고 들어온 줄은 보여 주도록 두 줄만 다시 그린다.
    void ShowCaretLine()
    {
        var line = _area.Caret.Line;
        if (line == _shownLine) return;
        var previous = _shownLine;
        _shownLine = line;
        if (!_enabled) return;

        var document = _area.Document;
        if (previous >= 1 && previous <= document.LineCount) _area.TextView.Redraw(document.GetLineByNumber(previous));
        if (line <= document.LineCount) _area.TextView.Redraw(document.GetLineByNumber(line));
    }

    public override int GetFirstInterestedOffset(int startOffset)
    {
        if (!_enabled || _marks.Count == 0) return -1;

        var visual = CurrentContext.VisualLine;
        var end = visual.LastDocumentLine.EndOffset;
        var index = FirstEndingAfter(startOffset);
        for (; index < _marks.Count && _marks[index].Start < end; index++)
        {
            var start = Math.Max(_marks[index].Start, startOffset);
            if (!OnCaretLine(start)) return start;
        }
        return -1;
    }

    public override VisualLineElement? ConstructElement(int offset)
    {
        var index = FirstEndingAfter(offset);
        if (index >= _marks.Count || _marks[index].Start > offset) return null;

        // 기호는 한 줄 안에만 있지만, 줄 끝을 넘지 않게 한 번 더 자른다.
        var line = _area.Document.GetLineByOffset(offset);
        var mark = _marks[index];
        var end = Math.Min(mark.End, line.EndOffset);
        if (end <= offset) return null;

        // 제목의 #은 단계 아이콘으로 바꿔 그린다(Doom의 org-superstar). 색과 크기는 제목 줄의 것을 따른다.
        if (mark.Heading > 0 && offset == mark.Start)
        {
            var icon = MarkdownHighlight.HeadingIcons[Math.Min(mark.Heading, MarkdownHighlight.HeadingIcons.Length) - 1];
            return new FormattedTextElement(icon + " ", end - offset);
        }
        return new HiddenMark(end - offset);
    }

    bool OnCaretLine(int offset) => _area.Document.GetLineByOffset(offset).LineNumber == _shownLine;

    // End가 offset보다 큰 첫 기호. 기호는 차례대로 겹치지 않게 들어 있다.
    int FirstEndingAfter(int offset)
    {
        int low = 0, high = _marks.Count;
        while (low < high)
        {
            var middle = (low + high) / 2;
            if (_marks[middle].End <= offset) low = middle + 1;
            else high = middle;
        }
        return low;
    }

    // 폭 없이 숨은 글. 커서는 이 안에 서지 않는다.
    sealed class HiddenMark(int length) : VisualLineElement(1, length)
    {
        public override TextRun CreateTextRun(int startVisualColumn, ITextRunConstructionContext context) => new TextHidden(1);

        public override int GetNextCaretPosition(int visualColumn, LogicalDirection direction, CaretPositioningMode mode) => -1;
    }
}
