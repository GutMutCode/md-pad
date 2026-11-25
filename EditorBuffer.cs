using System.Windows;
using System.Windows.Documents;
using System.Windows.Input;
using System.Windows.Media.TextFormatting;
using System.Windows.Threading;
using ICSharpCode.AvalonEdit;
using ICSharpCode.AvalonEdit.Document;
using ICSharpCode.AvalonEdit.Editing;
using ICSharpCode.AvalonEdit.Folding;
using ICSharpCode.AvalonEdit.Rendering;

namespace MdPad;

// 편집 명령이 보는 글. 평소에는 문서 전체이고, 구역만 보기 중에는 그 구역이 문서 전체인 것처럼 보인다.
// 위치는 모두 이 글을 기준으로 하므로 명령이 보이지 않는 곳을 고칠 수 없다. 저장은 Editor.Text(항상 문서 전체)로 한다.
sealed class EditorBuffer
{
    readonly TextEditor _editor;
    readonly TextArea _area;
    readonly SearchHighlighter _highlighter = new();
    TextDocument _document;
    FoldingManager _foldingManager;
    Narrowing? _narrow;
    string? _narrowedText;
    bool _typing;
    int _scrollTarget = -1;

    public EditorBuffer(TextEditor editor)
    {
        _editor = editor;
        _area = editor.TextArea;
        _document = editor.Document;
        Current = new DocumentState(_document);
        Configure();
        _area.TextView.BackgroundRenderers.Add(_highlighter);

        _foldingManager = InstallFolding();
        Folds = new Folds(this, _foldingManager, _document);

        // 이어서 친 글은 실행 취소 한 번으로 함께 되돌린다. 커서를 옮기거나 다른 편집을 하면 새 묶음이 시작된다.
        _area.TextEntering += (_, e) =>
        {
            _typing = true;
            _document.UndoStack.StartContinuedUndoGroup();
            if (!TypePair(e.Text)) return;

            // 짝 글자로 대신 고쳤으면 AvalonEdit은 글을 넣지 않고 TextEntered도 부르지 않는다.
            e.Handled = true;
            _document.UndoStack.EndUndoGroup();
            _typing = false;
            _area.Caret.BringCaretToView();
        };
        _area.TextEntered += (_, _) =>
        {
            _document.UndoStack.EndUndoGroup();
            _typing = false;
        };
        _document.UpdateFinished += OnUpdateFinished;
        _document.Changed += OnDocumentChanged;
        _area.Caret.PositionChanged += (_, _) => OnCaretMoved();
        _area.SelectionChanged += (_, _) => KeepSelectionInside();
        CommandManager.AddPreviewExecutedHandler(_area, OnPreviewCommand);
    }

    public event Action? NarrowChanged;

    public Folds Folds { get; }

    // 지금 편집기에 올라와 있는 문서.
    public DocumentState Current { get; private set; }

    // 편집기에 다른 문서를 올린다. 내린 문서의 커서, 스크롤, 접힘, 구역만 보기, 실행 취소 기록은 그대로 남는다.
    public void Switch(DocumentState next)
    {
        if (next == Current) return;

        Remember();
        Release();

        Current = next;
        _document = next.Document;
        _editor.Document = next.Document;
        _document.UpdateFinished += OnUpdateFinished;
        _document.Changed += OnDocumentChanged;
        _foldingManager = InstallFolding();
        Folds.Bind(_foldingManager, _document);
        Folds.Restore(next.ClosedFolds);
        if (next.NarrowRange is { } range) _narrow = new Narrowing(_area, range.Start, range.End);

        _editor.Select(Math.Min(next.Caret, _document.TextLength), 0);
        var scroll = next.ScrollOffset;
        _editor.Dispatcher.BeginInvoke(() => _editor.ScrollToVerticalOffset(scroll), DispatcherPriority.Loaded);
        _highlighter.Current = -1;
        UpdateHighlightLimit();
        NarrowChanged?.Invoke();
    }

    // 커서, 스크롤, 접힘, 구역만 보기를 문서에 적어 둔다. 다른 칸이 이 문서를 같은 모습으로 열 수 있다.
    public void Remember()
    {
        Current.Caret = _area.Caret.Offset;
        Current.ScrollOffset = _editor.VerticalOffset;
        Current.ClosedFolds = Folds.Snapshot();
        Current.NarrowRange = _narrow is { } narrow ? (narrow.Start, narrow.End) : null;
    }

    // 칸을 닫을 때. 문서는 다른 칸이나 문서 목록에 그대로 남으므로 이 편집기가 문서에 건 것만 뗀다.
    public void Detach()
    {
        Remember();
        Release();
        _editor.Document = new TextDocument();
    }

    void Release()
    {
        _narrow?.Dispose();
        _narrow = null;
        _narrowedText = null;
        FoldingManager.Uninstall(_foldingManager);
        _document.UpdateFinished -= OnUpdateFinished;
        _document.Changed -= OnDocumentChanged;
    }

    FoldingManager InstallFolding()
    {
        var manager = FoldingManager.Install(_area);
        _area.LeftMargins.Remove(_area.LeftMargins.OfType<FoldingMargin>().Single());
        return manager;
    }

    // 지금 표시 중인 찾을 글.
    public string? Highlighted => _highlighter.Query;

    public void SetSearchColors(System.Windows.Media.Brush match, System.Windows.Media.Brush current)
    {
        _highlighter.MatchBrush = match;
        _highlighter.CurrentBrush = current;
        _area.TextView.InvalidateLayer(_highlighter.Layer);
    }

    // 찾은 글자를 표시한다. query가 null이면 지운다. current는 더 진하게 표시할 일치 위치다.
    public void Highlight(string? query, bool wholeWord = false, int current = -1)
    {
        _highlighter.Query = query;
        _highlighter.WholeWord = wholeWord;
        _highlighter.Current = current < 0 ? -1 : current + Base;
        UpdateHighlightLimit();
        _area.TextView.InvalidateLayer(KnownLayer.Selection);
    }

    void UpdateHighlightLimit() => _highlighter.Limit = _narrow is { } narrow ? (narrow.Start, narrow.End) : null;

    public bool IsNarrowed => _narrow is not null;

    // 명령이 줄을 넣을 때 쓰는 줄바꿈. 문서의 첫 줄바꿈을 따른다(Mac에서 만든 글은 LF, Windows 메모장 글은 CRLF).
    // Windows의 기본값(CRLF)을 섞어 넣으면, 저장한 파일과 편집기의 글이 달라져 Git 동기화가 문서를 다시 읽는다.
    public string Newline => _document.GetLineByNumber(1).DelimiterLength == 2 ? "\r\n" : "\n";

    // 이 글이 문서에서 시작하는 위치.
    public int Base => _narrow?.Start ?? 0;

    public bool IsLoaded => _editor.IsLoaded;

    public string Text => _narrow is { } narrow
        ? _narrowedText ??= _document.GetText(narrow.Start, narrow.End - narrow.Start)
        : _document.Text;

    public int SelectionStart => Math.Clamp(_editor.SelectionStart - Base, 0, Text.Length);

    public int SelectionLength => Math.Min(_editor.SelectionLength, Text.Length - SelectionStart);

    public int CaretIndex => Math.Clamp(_area.Caret.Offset - Base, 0, Text.Length);

    public string SelectedText
    {
        get => _editor.SelectedText;
        set
        {
            if (ReadOnly) return;

            var start = _editor.SelectionStart;
            _document.Replace(start, _editor.SelectionLength, value);
            _editor.Select(start, value.Length);
        }
    }

    // 그림을 띄운 칸에서는 명령이 글을 고치지 않는다. 키로 치는 글은 편집기의 IsReadOnly가 막는다.
    public bool ReadOnly { get; set; }

    public void Select(int start, int length) => _editor.Select(start + Base, length);

    // 글자 그대로 바꾼다. 선택과 커서는 건드리지 않는다.
    public void Replace(int start, int length, string value)
    {
        if (!ReadOnly) _document.Replace(start + Base, length, value);
    }

    // 짝 글자(AutoPairs)로 친 글을 고친다. 글을 넣었으면 true다.
    bool TypePair(string typed)
    {
        if (typed is "\r\n" or "\r") typed = "\n";
        if (typed.Length == 0 || !AutoPairs.Handles(typed[^1])) return false;

        // 입력기는 조합을 마친 글자와 다음 글자를 한 번에 보내기도 한다(한). 앞 글자는 그대로 넣고 마지막 글자만 본다.
        var front = typed[..^1];
        if (front.Length > 0)
        {
            var start = SelectionStart;
            Replace(start, SelectionLength, front);
            Select(start + front.Length, 0);
        }

        var c = typed[^1];
        var newline = TextUtilities.GetNewLineFromDocument(_document, _area.Caret.Line);
        if (Apply(AutoPairs.Type(Text, SelectionStart, SelectionLength, c, newline))) return true;
        if (front.Length == 0) return false;

        var at = SelectionStart;
        Replace(at, 0, c.ToString());
        Select(at + 1, 0);
        return true;
    }

    bool Apply(AutoPairs.Edit? edit)
    {
        if (edit is not { } change) return false;

        Replace(change.Start, change.Length, change.Text);
        Select(change.Caret, change.Selected);
        return true;
    }

    public void BeginChange() => _editor.BeginChange();

    public void EndChange() => _editor.EndChange();

    public bool CanUndo => _document.UndoStack.CanUndo;

    public bool CanRedo => _document.UndoStack.CanRedo;

    // 입력이 앞선 변경과 묶이지 않게 끊는다.
    public void SealUndo()
    {
        if (_document.IsInUpdate) return;

        _document.UndoStack.StartUndoGroup();
        _document.UndoStack.EndUndoGroup();
    }

    public bool Undo() => StayInside(_document.UndoStack.Undo, _document.UndoStack.Redo);

    public bool Redo() => StayInside(_document.UndoStack.Redo, _document.UndoStack.Undo);

    // Emacs처럼 구역 밖을 바꾸는 실행 취소는 하지 않는다. 보이지 않는 글이 바뀌기 때문이다.
    bool StayInside(Action run, Action revert)
    {
        if (_narrow is not { } narrow)
        {
            run();
            return true;
        }

        var (start, end) = (narrow.Start, narrow.End);
        var outside = false;
        void Watch(object? sender, DocumentChangeEventArgs e) =>
            outside |= e.Offset < narrow.Start || e.Offset + e.RemovalLength > narrow.End;

        _document.Changing += Watch;
        run();
        _document.Changing -= Watch;
        if (!outside) return true;

        revert();
        narrow.MoveTo(start, end);
        OnDocumentChanged();
        return false;
    }

    // 지금 보이는 글의 일부만 남기고 숨긴다.
    public void Narrow(int start, int end)
    {
        Folds.PrepareToNarrow(start, end);
        var (from, to) = (start + Base, end + Base);
        _narrow?.Dispose();
        _narrow = new Narrowing(_area, from, to);
        _narrowedText = null;
        UpdateHighlightLimit();
        OnCaretMoved();
        NarrowChanged?.Invoke();
    }

    public void Widen()
    {
        if (_narrow is null) return;

        _narrow.Dispose();
        _narrow = null;
        _narrowedText = null;
        UpdateHighlightLimit();
        _area.TextView.Redraw();
        NarrowChanged?.Invoke();
    }

    // 문서를 통째로 바꾼다. 실행 취소 기록에 남지 않는다.
    public void Load(string text)
    {
        ShowEverything();
        Current.Marks.Clear();
        _editor.Text = text;
    }

    // 화면 오류에서 벗어날 때도 쓴다. 문서는 그대로다.
    public void ShowEverything()
    {
        Widen();
        Folds.Clear();
    }

    public void ScrollIntoView(int index)
    {
        if (!IsLoaded) return;

        MakeVisible(index);

        // 줄바꿈된 긴 문단은 그려 봐야 높이를 알 수 있으므로 그린 뒤에 한 번 더 맞춘다.
        var queued = _scrollTarget >= 0;
        _scrollTarget = index;
        if (queued) return;

        _editor.Dispatcher.BeginInvoke(() =>
        {
            var target = _scrollTarget;
            _scrollTarget = -1;
            if (target <= Text.Length) MakeVisible(target);
        }, DispatcherPriority.Loaded);
    }

    // AvalonEdit은 그려 보지 않은 줄을 한 줄 높이로 어림한다. 줄바꿈된 긴 문단을 여럿 건너뛰면, 굴린 뒤 화면에 들어온
    // 문단이 그려지며 높이가 늘어 커서가 다시 화면 밖으로 밀린다. 더 굴러가지 않을 때까지 그려 보고 다시 맞춘다.
    void MakeVisible(int index)
    {
        var view = _area.TextView;
        var position = new TextViewPosition(_document.GetLocation(index + Base));
        for (var pass = 0; pass < 8; pass++)
        {
            var before = view.ScrollOffset;
            var top = view.GetVisualPosition(position, VisualYPosition.LineTop);
            var bottom = view.GetVisualPosition(position, VisualYPosition.LineBottom);
            view.MakeVisible(new Rect(top.X, top.Y, 1, bottom.Y - top.Y));
            if (view.ScrollOffset == before) return;
            view.UpdateLayout();
        }
    }

    // 본문 줄 높이의 이 배수를 넘으면 그림이 든 줄로 본다. 가장 큰 제목(1.4배)은 넘지 않는다.
    const double TallLine = 2.5;

    // 글자 하나가 편집기 안에서 차지하는 자리.
    public Rect CharacterRect(int index)
    {
        var view = _area.TextView;
        var position = new TextViewPosition(_document.GetLocation(index + Base));
        var top = view.GetVisualPosition(position, VisualYPosition.LineTop) - view.ScrollOffset;
        var bottom = view.GetVisualPosition(position, VisualYPosition.LineBottom) - view.ScrollOffset;

        // 그림(InlineImages)과 한 줄에 놓인 글자는 줄이 그림만큼 높다. 그때는 글자 높이만 돌려주어 커서가 그림만큼 커지지 않게 한다.
        if (bottom.Y - top.Y > view.DefaultLineHeight * TallLine)
        {
            top = view.GetVisualPosition(position, VisualYPosition.TextTop) - view.ScrollOffset;
            bottom = view.GetVisualPosition(position, VisualYPosition.TextBottom) - view.ScrollOffset;
        }
        var origin = view.TranslatePoint(top, _editor);
        return new Rect(origin.X, origin.Y, 0, bottom.Y - top.Y);
    }

    public int ViewLines() => Math.Max(2, (int)(_editor.ViewportHeight / _area.TextView.DefaultLineHeight));

    // 글자가 있는 줄을 화면의 맨 위(0)·가운데(0.5)·맨 아래(1)로 굴린다(Vim의 zt zz zb). 줄바꿈된 줄은 그 줄 전체를 맞춘다.
    // 화면에 그리면 위쪽 줄의 높이가 바뀔 수 있으므로 그린 뒤에 한 번 더 맞춘다.
    public void ScrollLineTo(int index, double place)
    {
        if (!IsLoaded) return;

        AlignLine(index, place);
        _editor.Dispatcher.BeginInvoke(() =>
        {
            if (index <= Text.Length) AlignLine(index, place);
        }, DispatcherPriority.Loaded);
    }

    void AlignLine(int index, double place)
    {
        var line = _area.TextView.GetOrConstructVisualLine(_document.GetLineByOffset(index + Base));
        _editor.ScrollToVerticalOffset(Math.Max(0, line.VisualTop - place * (_editor.ViewportHeight - line.Height)));
    }

    // 줄바꿈된 화면 줄 단위로 움직인 뒤의 위치.
    public int MoveDisplayLines(int index, int delta)
    {
        Select(index, 0);
        var command = delta > 0 ? EditingCommands.MoveDownByLine : EditingCommands.MoveUpByLine;
        for (var n = 0; n < Math.Abs(delta); n++) command.Execute(null, _area);
        return SelectionStart;
    }

    void Configure()
    {
        var options = _editor.Options;
        options.EnableHyperlinks = false;
        options.EnableEmailHyperlinks = false;
        options.CutCopyWholeLine = false;
        options.EnableRectangularSelection = false;
        options.HideCursorWhileTyping = false;
        // 문서 끝에서도 zt로 줄을 화면 맨 위에 올릴 수 있게, 마지막 줄 아래로도 굴린다(Doom Emacs처럼).
        options.AllowScrollBelowDocument = true;
        _area.IndentationStrategy = null;
        _area.SelectionCornerRadius = 0;
        _area.SelectionBorder = null;

        // MdPad의 단축키(Ctrl+I, Alt+Shift+방향키)와 겹치는 기본 키를 뺀다. Ctrl+D는 줄이 지워지는 키라 막는다.
        AvalonEditCommands.DeleteLine.InputGestures.Clear();
        AvalonEditCommands.IndentSelection.InputGestures.Clear();
        foreach (var handler in _area.DefaultInputHandler.NestedInputHandlers.OfType<TextAreaInputHandler>())
        {
            var boxSelection = handler.InputBindings.OfType<KeyBinding>().Where(b => b.Modifiers.HasFlag(ModifierKeys.Alt)).ToList();
            foreach (var binding in boxSelection) handler.InputBindings.Remove(binding);
        }
    }

    void OnUpdateFinished(object? sender, EventArgs e)
    {
        if (!_typing) SealUndo();
    }

    void OnDocumentChanged(object? sender, DocumentChangeEventArgs e) => OnDocumentChanged();

    void OnDocumentChanged()
    {
        _narrowedText = null;
        if (_narrow is not { } narrow) return;

        if (narrow.IsStale) Widen();
        else narrow.UpdateHiddenLines();
    }

    void OnCaretMoved()
    {
        if (!_typing) SealUndo();
        if (_narrow is not { } narrow) return;

        var offset = _area.Caret.Offset;
        var inside = Math.Clamp(offset, narrow.Start, narrow.End);
        if (offset != inside) _area.Caret.Offset = inside;
    }

    void KeepSelectionInside()
    {
        if (_narrow is not { } narrow || _area.Selection.IsEmpty) return;

        var selected = _area.Selection.SurroundingSegment;
        var start = Math.Max(selected.Offset, narrow.Start);
        var end = Math.Min(selected.EndOffset, narrow.End);
        if (start != selected.Offset || end != selected.EndOffset) _area.Selection = Selection.Create(_area, start, Math.Max(start, end));
    }

    void OnPreviewCommand(object sender, ExecutedRoutedEventArgs e)
    {
        // 빈 짝 안의 Backspace는 짝을 함께 지운다(AutoPairs).
        if (e.Command == EditingCommands.Backspace && AutoPairs.Backspace(Text, SelectionStart, SelectionLength) is { } pair)
        {
            BeginChange();
            Apply(pair);
            EndChange();
            e.Handled = true;
            return;
        }

        if (_narrow is null) return;

        if (e.Command == ApplicationCommands.Undo)
        {
            Undo();
            e.Handled = true;
        }
        else if (e.Command == ApplicationCommands.Redo)
        {
            Redo();
            e.Handled = true;
        }
        else if (e.Command == ApplicationCommands.SelectAll)
        {
            Select(0, Text.Length);
            e.Handled = true;
        }
    }

    // 구역만 보기: 구역 앞뒤의 글을 화면에서 숨기고, 입력도 구역 안에서만 받는다.
    sealed class Narrowing : VisualLineElementGenerator, IReadOnlySectionProvider, IDisposable
    {
        readonly TextArea _area;
        readonly TextDocument _document;
        readonly IReadOnlySectionProvider _previousProvider;
        TextAnchor _start;
        TextAnchor _end;
        CollapsedLineSection? _hiddenAbove;
        CollapsedLineSection? _hiddenBelow;

        public Narrowing(TextArea area, int start, int end)
        {
            _area = area;
            _document = area.Document;
            (_start, _end) = CreateAnchors(start, end);
            _previousProvider = area.ReadOnlySectionProvider;

            // 접기보다 먼저 물어봐야 숨긴 곳 안의 접힘을 건너뛴다.
            area.TextView.ElementGenerators.Insert(0, this);
            area.ReadOnlySectionProvider = this;
            UpdateHiddenLines();
            area.TextView.Redraw();
        }

        public int Start => _start.Offset;

        public int End => _end.Offset;

        // 문서가 통째로 바뀌면 구역이 사라진다.
        public bool IsStale => _start.IsDeleted || _end.IsDeleted || End < Start;

        (TextAnchor, TextAnchor) CreateAnchors(int start, int end)
        {
            // 구역 맨 앞과 맨 끝에 넣은 글은 구역에 들어간다.
            var first = _document.CreateAnchor(start);
            first.MovementType = AnchorMovementType.BeforeInsertion;
            var last = _document.CreateAnchor(end);
            last.MovementType = AnchorMovementType.AfterInsertion;
            return (first, last);
        }

        public void MoveTo(int start, int end) => (_start, _end) = CreateAnchors(start, end);

        public void UpdateHiddenLines()
        {
            var first = _document.GetLineByOffset(Start);
            var last = _document.GetLineByOffset(End);
            _hiddenAbove = Collapse(_hiddenAbove, first.LineNumber > 1 ? _document.GetLineByNumber(2) : null, first);
            _hiddenBelow = Collapse(_hiddenBelow, last.NextLine, _document.Lines[^1]);
        }

        CollapsedLineSection? Collapse(CollapsedLineSection? current, DocumentLine? from, DocumentLine to)
        {
            if (current is { IsCollapsed: true } && current.Start == from && current.End == to) return current;

            current?.Uncollapse();
            return from is null ? null : _area.TextView.CollapseLines(from, to);
        }

        public void Dispose()
        {
            _hiddenAbove?.Uncollapse();
            _hiddenBelow?.Uncollapse();
            _area.TextView.ElementGenerators.Remove(this);
            _area.ReadOnlySectionProvider = _previousProvider;
        }

        public override int GetFirstInterestedOffset(int startOffset)
        {
            if (Start > 0 && startOffset <= 0) return 0;
            return End < _document.TextLength && startOffset <= End ? End : -1;
        }

        public override VisualLineElement? ConstructElement(int offset)
        {
            if (offset == 0 && Start > 0) return new HiddenText(Start, beforeText: true);
            return offset == End && End < _document.TextLength ? new HiddenText(_document.TextLength - End, beforeText: false) : null;
        }

        public bool CanInsert(int offset) => Start <= offset && offset <= End;

        public IEnumerable<ISegment> GetDeletableSegments(ISegment segment)
        {
            var start = Math.Max(segment.Offset, Start);
            var end = Math.Min(segment.EndOffset, End);
            if (end > start) yield return new TextSegment { StartOffset = start, EndOffset = end };
        }

        sealed class HiddenText(int length, bool beforeText) : VisualLineElement(1, length)
        {
            public override bool HandlesLineBorders => true;

            public override TextRun CreateTextRun(int startVisualColumn, ITextRunConstructionContext context) => new TextHidden(1);

            // 커서는 숨긴 글의 보이는 쪽 끝에만 설 수 있다.
            public override int GetNextCaretPosition(int visualColumn, LogicalDirection direction, CaretPositioningMode mode)
            {
                var stop = beforeText ? VisualColumn + 1 : VisualColumn;
                if (direction == LogicalDirection.Forward) return visualColumn < stop ? stop : -1;
                return visualColumn > stop ? stop : -1;
            }
        }
    }
}
