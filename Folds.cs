using ICSharpCode.AvalonEdit.Document;
using ICSharpCode.AvalonEdit.Folding;

namespace MdPad;

// org-mode와 Doom Emacs의 접기. 화면에서 줄을 숨길 뿐 문서는 그대로다. 위치는 모두 EditorBuffer의 글 기준이다.
sealed class Folds
{
    const string Placeholder = "...";

    readonly EditorBuffer _buffer;
    FoldingManager _manager;
    TextDocument _document;
    readonly List<string> _replaced = [];
    int _cycleStep;

    public Folds(EditorBuffer buffer, FoldingManager manager, TextDocument document)
    {
        _buffer = buffer;
        _manager = manager;
        _document = document;
        document.Changing += OnDocumentChanging;
        document.UpdateFinished += OnUpdateFinished;
    }

    // 편집기에 다른 문서가 올라왔을 때.
    public void Bind(FoldingManager manager, TextDocument document)
    {
        _document.Changing -= OnDocumentChanging;
        _document.UpdateFinished -= OnUpdateFinished;
        _manager = manager;
        _document = document;
        _cycleStep = 0;
        _replaced.Clear();
        document.Changing += OnDocumentChanging;
        document.UpdateFinished += OnUpdateFinished;
    }

    // 문서를 내릴 때 접힌 곳을 문서 기준 위치로 기억하고, 올릴 때 되살린다.
    public List<(int Start, int End)> Snapshot() =>
        _manager.AllFoldings.Where(fold => fold.IsFolded).Select(fold => (fold.StartOffset, fold.EndOffset)).ToList();

    public void Restore(List<(int Start, int End)> folds)
    {
        foreach (var (start, end) in folds)
        {
            if (end > _document.TextLength) continue;

            var fold = _manager.CreateFolding(start, end);
            fold.Title = Placeholder;
            fold.IsFolded = true;
        }
    }

    public IEnumerable<(int Start, int End)> Closed =>
        _manager.AllFoldings.Where(fold => fold.IsFolded).Select(fold => (fold.StartOffset - _buffer.Base, fold.EndOffset - _buffer.Base));

    // 위치가 접혀서 보이지 않으면 그 접힘을 돌려준다. 겹쳐 있으면 가장 바깥쪽이다.
    public (int Start, int End)? Around(int index)
    {
        (int Start, int End)? found = null;
        foreach (var fold in Closed)
        {
            if (fold.Start < index && index <= fold.End && (found is null || fold.Start < found.Value.Start)) found = fold;
        }
        return found;
    }

    // 줄 끝에서 시작하는 접힘이 끝나는 위치.
    public int? EndOwnedBy(int lineEnd)
    {
        foreach (var fold in Closed)
        {
            if (fold.Start == lineEnd) return fold.End;
        }
        return null;
    }

    // TAB, za: 접혀 있으면 한 단계 펴고(Doom Emacs처럼 하위 제목은 접힌 채로), 아니면 접는다. 접을 것이 없으면 false.
    public bool Toggle(int index)
    {
        _cycleStep = 0;
        var map = new Outline.Map(_buffer.Text);
        var line = map.Locate(index);
        if (IsClosed(map, line))
        {
            OpenOneLevel(map, line);
            return true;
        }
        return map.FoldTarget(line, stopAtItem: true) is { } owner && Close(map, owner);
    }

    // zc, zC: 커서가 있는 구역을 접는다. 접을 것이 없으면 false.
    public bool Close(int index)
    {
        _cycleStep = 0;
        var map = new Outline.Map(_buffer.Text);
        return map.FoldTarget(map.Locate(index), stopAtItem: false) is { } owner && Close(map, owner);
    }

    // zo: 접힌 줄을 한 단계 편다.
    public void Open(int index)
    {
        _cycleStep = 0;
        var map = new Outline.Map(_buffer.Text);
        var line = map.Locate(index);
        if (IsClosed(map, line)) OpenOneLevel(map, line);
    }

    // zO: 하위까지 모두 편다.
    public void OpenSubtree(int index)
    {
        _cycleStep = 0;
        var map = new Outline.Map(_buffer.Text);
        var line = map.Locate(index);
        var start = map.Spans[line].End;
        var end = Math.Max(EndOwnedBy(start) ?? start, map.FoldEnd(line) is { } last ? map.Spans[last].End : start);
        foreach (var fold in Closed.Where(fold => fold.Start >= start && fold.End <= end).ToList()) Remove(fold.Start);
    }

    // zM: 맨 위 제목만 남긴다.
    public void CloseAll() => ShowLevels(1);

    // zR
    public void OpenAll()
    {
        _cycleStep = 0;
        foreach (var fold in InsideBuffer().ToList()) _manager.RemoveFolding(fold);
    }

    // zr: 제목을 한 단계 더 보여 준다.
    public void ShowMoreLevels()
    {
        var map = new Outline.Map(_buffer.Text);
        var next = VisibleLevel(map) + 1;
        if (next > MaxLevel(map)) OpenAll();
        else ShowLevels(next, map);
    }

    // zm: 제목을 한 단계 덜 보여 준다.
    public void ShowFewerLevels()
    {
        var map = new Outline.Map(_buffer.Text);
        ShowLevels(Math.Max(1, VisibleLevel(map) - 1), map);
    }

    // zA, Shift+Tab: org-mode의 전체 순환. 맨 위 제목만 → 제목 전체 → 모두 펼침.
    public void CycleAll()
    {
        var step = (_cycleStep + 1) % 3;
        if (step == 1) ShowLevels(1);
        else if (step == 2)
        {
            var map = new Outline.Map(_buffer.Text);
            ShowLevels(MaxLevel(map), map);
        }
        else OpenAll();
        _cycleStep = step;
    }

    // 구역만 보기 전에 부른다. 구역 자신이 접혀 있으면 제목만 보이므로 펴고, 구역 끝을 넘는 접힘은 구역 끝까지로 줄인다.
    // 넘는 부분은 구역 뒤의 빈 줄뿐이지만, 그대로 두면 구역 뒤의 숨긴 글이 화면에 나타난다.
    public void PrepareToNarrow(int start, int end)
    {
        Open(start);
        var limit = end + _buffer.Base;
        foreach (var fold in _manager.AllFoldings.Where(fold => fold.StartOffset < limit && fold.EndOffset > limit).ToList())
        {
            fold.Length = limit - fold.StartOffset;
        }
    }

    // 지금 보이는 글의 접힘을 모두 없앤다. 새 문서를 열 때 쓴다.
    public void Clear()
    {
        _cycleStep = 0;
        _manager.Clear();
    }

    // 위치가 보이도록 그곳을 숨긴 접힘을 편다.
    public void Reveal(int index)
    {
        while (Around(index) is { } fold) Remove(fold.Start);
    }

    // 접힌 곳에 들어간 커서를 접힌 줄 끝으로 옮긴다.
    public void MoveCaretOutOfFold()
    {
        if (Around(_buffer.SelectionStart) is { } fold) _buffer.Select(fold.Start, 0);
    }

    void ShowLevels(int level, Outline.Map? map = null)
    {
        OpenAll();
        map ??= new Outline.Map(_buffer.Text);
        foreach (var (line, headingLevel) in map.Headings)
        {
            if (headingLevel > level) continue;

            var last = headingLevel == level ? map.FoldEnd(line) : map.BodyEnd(line);
            if (last is { } end) Create(map.Spans, line, end);
        }
    }

    // Doom Emacs의 +org--get-foldlevel: 접힌 제목 중 가장 깊은 단계. 접힌 것이 없으면 모두 보이는 상태다.
    int VisibleLevel(Outline.Map map)
    {
        var closed = Closed.ToList();
        var starts = closed.Select(fold => fold.Start).ToHashSet();
        // Around()와 같이 접힘 시작 바로 뒤부터 끝까지가 숨은 곳이다.
        var hidden = new RangeSet(closed.Select(fold => (fold.Start + 1, fold.End + 1)));
        var deepest = 0;
        foreach (var (line, level) in map.Headings)
        {
            if (starts.Contains(map.Spans[line].End) && !hidden.Contains(map.Spans[line].Start)) deepest = Math.Max(deepest, level);
        }
        return deepest > 0 ? deepest : MaxLevel(map) + 1;
    }

    static int MaxLevel(Outline.Map map) => map.Headings.Select(heading => heading.Level).DefaultIfEmpty(0).Max();

    bool IsClosed(Outline.Map map, int line) => EndOwnedBy(map.Spans[line].End) is not null;

    bool Close(Outline.Map map, int owner)
    {
        if (map.FoldEnd(owner) is not { } last) return false;

        Create(map.Spans, owner, last);
        return true;
    }

    void OpenOneLevel(Outline.Map map, int line)
    {
        Remove(map.Spans[line].End);
        foreach (var child in map.ChildHeadings(line)) Close(map, child);
    }

    void Create(List<(int Start, int End)> spans, int owner, int last)
    {
        var start = spans[owner].End + _buffer.Base;
        var end = spans[last].End + _buffer.Base;
        RemoveAtDocumentOffset(start);
        var fold = _manager.CreateFolding(start, end);
        fold.Title = Placeholder;
        fold.IsFolded = true;
    }

    void Remove(int start) => RemoveAtDocumentOffset(start + _buffer.Base);

    void RemoveAtDocumentOffset(int start)
    {
        foreach (var fold in _manager.GetFoldingsAt(start).ToList()) _manager.RemoveFolding(fold);
    }

    IEnumerable<FoldingSection> InsideBuffer()
    {
        var length = _buffer.Text.Length;
        return _manager.AllFoldings.Where(fold => fold.StartOffset - _buffer.Base >= 0 && fold.EndOffset - _buffer.Base <= length);
    }

    // 구역을 옮기면 글이 통째로 바뀌어 안에 있던 접힘이 사라진다. 글이 그대로 남아 있으면 되살린다.
    void OnDocumentChanging(object? sender, DocumentChangeEventArgs e)
    {
        if (e.RemovalLength == 0) return;

        foreach (var fold in _manager.AllFoldings)
        {
            if (!fold.IsFolded || fold.StartOffset < e.Offset || fold.EndOffset > e.Offset + e.RemovalLength) continue;

            var owner = _document.GetLineByOffset(fold.StartOffset);
            // 뒤 빈 줄은 함께 옮겨지지 않으므로 빼고 기억한다.
            _replaced.Add(_document.GetText(owner.Offset, fold.EndOffset - owner.Offset).TrimEnd());
        }
    }

    void OnUpdateFinished(object? sender, EventArgs e)
    {
        if (_replaced.Count == 0) return;

        // 편집 명령은 줄바꿈을 바꿔 넣기도 하므로 줄 단위로 찾는다.
        var text = _document.Text;
        var spans = Outline.LineSpans(text);
        var caret = _buffer.SelectionStart + _buffer.Base;
        foreach (var hidden in _replaced)
        {
            var lines = hidden.Split('\n').Select(line => line.TrimEnd('\r')).ToArray();
            for (var first = 0; first + lines.Length <= spans.Count; first++)
            {
                var start = spans[first].End;
                if (lines.Length < 2 || _manager.GetFoldingsAt(start).Any(fold => fold.IsFolded)) continue;
                if (!lines.Select((line, n) => text[spans[first + n].Start..spans[first + n].End] == line).All(same => same)) continue;

                // 뒤따르는 빈 줄도 다시 숨긴다.
                var last = first + lines.Length - 1;
                while (last + 1 < spans.Count && string.IsNullOrWhiteSpace(text[spans[last + 1].Start..spans[last + 1].End])) last++;
                var end = spans[last].End;
                if (start >= caret || caret >= end)
                {
                    var fold = _manager.CreateFolding(start, end);
                    fold.Title = Placeholder;
                    fold.IsFolded = true;
                }
                break;
            }
        }
        _replaced.Clear();
    }
}
