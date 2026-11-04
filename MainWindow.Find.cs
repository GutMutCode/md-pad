using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Threading;

namespace MdPad;

// 찾기: 현재 문서의 찾아 바꾸기 막대, 입력하는 대로 후보를 줄이는 찾기 창, 링크.
public partial class MainWindow
{
    const int MaxFolderSearchHits = 500;
    const int MaxHitTextLength = 200;

    readonly PickerModel _picker = new();
    readonly DispatcherTimer _pickerSearchTimer = new() { Interval = TimeSpan.FromMilliseconds(200) };
    Action<PickerItem?, string>? _pickerAccept;
    Func<string, CancellationToken, List<PickerItem>>? _pickerSearch;
    CancellationTokenSource? _pickerWork;

    // 찾기 창을 닫으면 돌아갈 곳. 없으면 편집기다.
    IInputElement? _pickerReturn;
    int _findCurrent = -1;
    int _findOrigin;

    bool IsFindOpen => FindPanel.Visibility == Visibility.Visible;

    bool IsPickerOpen => PickerPanel.Visibility == Visibility.Visible;

    // 문서의 한 곳으로 간다. 접혀 있으면 펴고, Vim이면 Ctrl+O로 돌아올 수 있다.
    void GoTo(int index, bool record = true)
    {
        if (_vim is not null)
        {
            _vim.JumpTo(index, record);
            return;
        }

        _buffer.Folds.Reveal(index);
        _buffer.Select(index, 0);
        _buffer.ScrollIntoView(index);
    }

    bool GoToFile(string path)
    {
        _vim?.RecordJump();
        if (OpenPath(path) is not { } problem) return true;

        ShowNotice(problem);
        return false;
    }

    // 찾아 바꾸기 막대. 글을 고른 채로 열면 그 글을 찾는다.
    void OpenFind(bool replace)
    {
        var selected = _buffer.SelectedText;
        _findOrigin = _buffer.SelectionStart;
        _findCurrent = -1;
        ReplaceRow.Visibility = replace ? Visibility.Visible : Visibility.Collapsed;
        FindPanel.Visibility = Visibility.Visible;
        if (selected.Length > 0 && !selected.Contains('\n')) FindInput.Text = selected;
        FindInput.Focus();
        FindInput.SelectAll();
        UpdateFindResults(jumpFromOrigin: true);
    }

    void CloseFind()
    {
        FindPanel.Visibility = Visibility.Collapsed;
        _findCurrent = -1;
        _buffer.Highlight(null);
        _vim?.UseSearch(FindInput.Text, show: false);
        Editor.Focus();
    }

    void GoToMatch(int index)
    {
        _findCurrent = index;
        _buffer.Folds.Reveal(index);
        _buffer.Select(index, 0);
        _buffer.ScrollIntoView(index);
        _vim?.AfterExternalEdit(enterInsert: false);
    }

    void UpdateFindResults(bool jumpFromOrigin)
    {
        var query = FindInput.Text;
        var matches = TextSearch.FindAll(_buffer.Text, query);
        if (jumpFromOrigin)
        {
            var target = matches.FindIndex(match => match >= _findOrigin);
            if (matches.Count > 0) GoToMatch(matches[Math.Max(target, 0)]);
            else _findCurrent = -1;
        }

        _buffer.Highlight(query.Length > 0 ? query : null, current: _findCurrent);
        var position = matches.IndexOf(_findCurrent);
        FindCount.Text = query.Length == 0 ? ""
            : matches.Count == 0 ? "없음"
            : position >= 0 ? $"{position + 1}/{matches.Count}"
            : $"{matches.Count}개";
    }

    void FindStep(bool forward)
    {
        var from = _findCurrent >= 0 ? _findCurrent : _buffer.SelectionStart;
        var found = TextSearch.Next(_buffer.Text, FindInput.Text, from, forward, wholeWord: false, out _);
        if (found >= 0) GoToMatch(found);
        UpdateFindResults(jumpFromOrigin: false);
    }

    void ReplaceCurrent()
    {
        var query = FindInput.Text;
        if (query.Length == 0) return;

        if (!TextSearch.FindAll(_buffer.Text, query).Contains(_findCurrent))
        {
            FindStep(forward: true);
            return;
        }

        var at = _findCurrent;
        var replacement = ReplaceInput.Text;
        _buffer.Replace(at, query.Length, replacement);

        // 바꾼 글 뒤에서 다음 곳을 찾는다.
        var found = TextSearch.Next(_buffer.Text, query, at + replacement.Length - 1, forward: true, wholeWord: false, out _);
        _findCurrent = found;
        if (found >= 0) GoToMatch(found);
        UpdateFindResults(jumpFromOrigin: false);
    }

    void ReplaceEverything()
    {
        var query = FindInput.Text;
        var matches = TextSearch.FindAll(_buffer.Text, query);
        if (matches.Count == 0) return;

        // 실행 취소 한 번으로 되돌아오도록 한 묶음으로 바꾼다.
        var replacement = ReplaceInput.Text;
        _buffer.BeginChange();
        for (var i = matches.Count - 1; i >= 0; i--) _buffer.Replace(matches[i], query.Length, replacement);
        _buffer.EndChange();

        _findCurrent = -1;
        _vim?.AfterExternalEdit(enterInsert: false);
        UpdateFindResults(jumpFromOrigin: false);
        FindCount.Text = $"{matches.Count}곳 바꿈";
    }

    void FindInput_TextChanged(object sender, TextChangedEventArgs e)
    {
        if (IsFindOpen) UpdateFindResults(jumpFromOrigin: true);
    }

    void FindInput_PreviewKeyDown(object sender, KeyEventArgs e)
    {
        var key = RealKey(e);
        if (key == Key.Escape) CloseFind();
        else if (key == Key.Return && Keyboard.Modifiers == ModifierKeys.Shift) FindStep(forward: false);

        // 찾을 글에서 Enter는 다음으로 가고, 바꿀 글에서는 바꾼 뒤 다음으로 간다.
        else if (key == Key.Return && sender == ReplaceInput) ReplaceCurrent();
        else if (key == Key.Return) FindStep(forward: true);
        else if (key == Key.A && Keyboard.Modifiers == ModifierKeys.Alt) ReplaceEverything();
        else return;
        e.Handled = true;
    }

    void ReplaceOne_Click(object sender, RoutedEventArgs e)
    {
        ReplaceCurrent();
        ReplaceInput.Focus();
    }

    void ReplaceAll_Click(object sender, RoutedEventArgs e)
    {
        ReplaceEverything();
        ReplaceInput.Focus();
    }

    void Pick(string title, List<PickerItem> items, Action<PickerItem> accept) =>
        OpenPicker(title, (item, _) =>
        {
            if (item is not null) accept(item);
        }, items);

    // 찾기 창을 연다. 입력마다 후보를 새로 만들어야 하면 search를 준다. accept는 고른 후보와 입력한 글을 받는다.
    void OpenPicker(string title, Action<PickerItem?, string> accept, List<PickerItem>? items = null, Func<string, CancellationToken, List<PickerItem>>? search = null)
    {
        CancelPickerWork();
        _pickerAccept = accept;
        _pickerSearch = search;
        _pickerReturn = null;
        PickerList.ItemTemplate = (DataTemplate)FindResource("PickerRow");
        PickerTitle.Text = title;
        PickerInput.Text = "";
        _picker.SetQuery("");
        _picker.SetItems(items ?? []);
        ShowPickerResults();
        PickerPanel.Visibility = Visibility.Visible;
        PickerInput.Focus();
    }

    void HidePicker()
    {
        CancelPickerWork();
        _pickerSearchTimer.Stop();
        _pickerAccept = null;
        _pickerSearch = null;
        PickerPanel.Visibility = Visibility.Collapsed;
        var closed = _pickerClosed;
        _pickerSelect = null;
        _pickerClosed = null;
        closed?.Invoke();
    }

    void ClosePicker()
    {
        var back = _pickerReturn;
        HidePicker();
        if (back?.Focus() != true) Editor.Focus();
    }

    void AcceptPicker()
    {
        var accept = _pickerAccept;
        var item = _picker.SelectedItem;
        var typed = PickerInput.Text;
        ClosePicker();
        accept?.Invoke(item, typed);
    }

    void CancelPickerWork()
    {
        _pickerWork?.Cancel();
        _pickerWork = null;
    }

    void ShowPickerResults()
    {
        PickerList.ItemsSource = _picker.Results;
        SyncPickerSelection();
        PickerCount.Text = _picker.MatchCount > _picker.Results.Count
            ? $"{_picker.Results.Count}/{_picker.MatchCount}개"
            : _picker.MatchCount > 0 ? $"{_picker.MatchCount}개" : "없음";
    }

    void SyncPickerSelection()
    {
        PickerList.SelectedIndex = _picker.Selected;
        if (PickerList.SelectedItem is { } selected) PickerList.ScrollIntoView(selected);
        _pickerSelect?.Invoke(_picker.SelectedItem);
    }

    void PickerInput_TextChanged(object sender, TextChangedEventArgs e)
    {
        if (!IsPickerOpen) return;

        if (_pickerSearch is null)
        {
            _picker.SetQuery(PickerInput.Text);
            ShowPickerResults();
            return;
        }

        // 폴더 검색은 파일을 읽으므로 입력이 멈춘 뒤에 찾는다.
        _pickerSearchTimer.Stop();
        _pickerSearchTimer.Start();
    }

    async Task RunPickerSearch()
    {
        if (_pickerSearch is not { } search) return;

        CancelPickerWork();
        var work = new CancellationTokenSource();
        _pickerWork = work;
        var query = PickerInput.Text;
        PickerCount.Text = "찾는 중…";
        try
        {
            var items = await Task.Run(() => search(query, work.Token), work.Token);
            if (_pickerWork != work) return;

            _picker.SetFilteredItems(items);
            ShowPickerResults();
        }
        catch (OperationCanceledException)
        {
            // 더 새로운 입력이 왔거나 창을 닫았다.
        }
    }

    void PickerInput_PreviewKeyDown(object sender, KeyEventArgs e)
    {
        var key = RealKey(e);
        var ctrl = Keyboard.Modifiers == ModifierKeys.Control;
        var delta = key switch
        {
            Key.Down => 1,
            Key.Up => -1,
            Key.PageDown => 10,
            Key.PageUp => -10,
            Key.J or Key.N when ctrl => 1,
            Key.K or Key.P when ctrl => -1,
            _ => 0,
        };
        if (delta != 0)
        {
            _picker.Move(delta);
            SyncPickerSelection();
        }
        else if (key == Key.Return)
        {
            AcceptPicker();
        }
        else if (key == Key.Escape)
        {
            ClosePicker();
        }
        else
        {
            return;
        }
        e.Handled = true;
    }

    void PickerInput_LostKeyboardFocus(object sender, KeyboardFocusChangedEventArgs e)
    {
        // 다른 곳을 누르면 닫는다. 다른 프로그램으로 갔다 오는 경우는 그대로 둔다.
        if (IsPickerOpen && e.NewFocus is DependencyObject focused && !PickerPanel.IsAncestorOf(focused)) HidePicker();
    }

    void PickerList_PreviewMouseLeftButtonDown(object sender, MouseButtonEventArgs e)
    {
        if (e.OriginalSource is not DependencyObject source || ItemsControl.ContainerFromElement(PickerList, source) is not ListBoxItem row) return;

        _picker.Select(PickerList.ItemContainerGenerator.IndexFromContainer(row));
        AcceptPicker();
        e.Handled = true;
    }

    // 파일을 찾을 폴더: 지금 문서의 프로젝트, 없으면 사이드바가 보던 곳.
    string SearchRoot()
    {
        if (_current.Path is { } path) return FileTree.ProjectRoot(Path.GetDirectoryName(path)!);
        return _sidebar.Tree.Root.Length > 0 ? _sidebar.Tree.Root : LastSidebarRoot();
    }

    // 폴더를 읽는 동안에도 창을 먼저 띄운다. 그 사이 입력한 글은 목록이 오면 바로 적용된다.
    async void OpenFilePicker(string title, string root, Action<PickerItem?, string> accept)
    {
        OpenPicker($"{title}: {root}", accept);
        PickerCount.Text = "읽는 중…";
        var work = new CancellationTokenSource();
        _pickerWork = work;
        try
        {
            var files = await Task.Run(() => ProjectFiles.List(root, work.Token), work.Token);
            if (_pickerWork != work) return;

            _picker.SetItems(files.Select(file => new PickerItem(Path.GetRelativePath(root, file), "", file)).ToList());
            ShowPickerResults();
        }
        catch (OperationCanceledException)
        {
            // 창을 닫았다.
        }
    }

    void PickFile()
    {
        var root = SearchRoot();
        OpenFilePicker("파일 찾기", root, (item, typed) =>
        {
            if (item?.Value is string file)
            {
                GoToFile(file);
            }
            else if (typed.Trim().Length > 0)
            {
                // Doom Emacs처럼 없는 이름을 입력하면 새 문서를 연다. 파일은 저장할 때 생긴다.
                _vim?.RecordJump();
                if (OpenOrCreate(Path.Combine(root, typed.Trim())) is { } problem) ShowNotice(problem);
            }
        });
    }

    void PickRecentFile()
    {
        var items = _recentFiles.Existing()
            .Where(file => _current.Path is null || !FileTree.SamePath(file, _current.Path))
            .Select(file => new PickerItem(Path.GetFileName(file), Path.GetDirectoryName(file) ?? "", file))
            .ToList();
        Pick("최근 파일", items, item => GoToFile((string)item.Value!));
    }

    void PickFolderSearch()
    {
        var root = SearchRoot();
        OpenPicker($"폴더에서 찾기: {root}", (item, typed) =>
        {
            if (item?.Value is not SearchHit hit || !GoToFile(hit.Path)) return;

            _buffer.Widen();
            var spans = Outline.LineSpans(_buffer.Text);
            GoTo(spans[Math.Min(hit.Line, spans.Count - 1)].Start + hit.Column, record: false);
            _vim?.UseSearch(typed, show: true);
        }, search: (query, token) => ProjectFiles.Search(root, query, MaxFolderSearchHits, token)
            .Select(hit => new PickerItem($"{Path.GetRelativePath(root, hit.Path)}:{hit.Line + 1}  {Shorten(hit.Text)}", "", hit))
            .ToList());
    }

    static string Shorten(string text) => text.Length > MaxHitTextLength ? text[..MaxHitTextLength] + "…" : text;

    void PickHeading()
    {
        var text = _buffer.Text;
        var spans = Outline.LineSpans(text);
        var caretLine = Outline.Locate(text, _buffer.SelectionStart).Line;
        var items = new List<PickerItem>();
        var nearest = 0;
        foreach (var (line, level) in Outline.Headings(text))
        {
            if (line <= caretLine) nearest = items.Count;
            var heading = Outline.HeadingText(text[spans[line].Start..spans[line].End]);
            items.Add(new PickerItem(new string(' ', (level - 1) * 2) + heading, "", spans[line].Start));
        }

        Pick("제목으로 이동", items, item => GoTo((int)item.Value!));

        // 지금 있는 구역의 제목에서 시작한다.
        _picker.Select(nearest);
        SyncPickerSelection();
    }

    void PickLine()
    {
        var text = _buffer.Text;
        var spans = Outline.LineSpans(text);
        var items = new List<PickerItem>();
        for (var line = 0; line < spans.Count; line++)
        {
            var content = text[spans[line].Start..spans[line].End];
            if (content.Trim().Length > 0) items.Add(new PickerItem($"{line + 1}: {Shorten(content.Trim())}", "", line));
        }

        OpenPicker("줄 찾기", (item, typed) =>
        {
            if (item?.Value is not int line) return;

            // 입력한 글이 그 줄에 그대로 있으면 그 글자로 간다.
            var content = text[spans[line].Start..spans[line].End];
            var at = typed.Length > 0 ? content.IndexOf(typed, TextSearch.ComparisonFor(typed)) : -1;
            GoTo(spans[line].Start + (at >= 0 ? at : content.Length - content.TrimStart().Length));
            _vim?.UseSearch(typed, show: true);
        }, items);
    }

    void PickDocument()
    {
        var items = _documents.ByRecentUse()
            .Select(document => new PickerItem((document.IsDirty ? "*" : "") + document.Name, document.Path is { } path ? Path.GetDirectoryName(path) ?? "" : "", document))
            .ToList();
        Pick("문서 목록", items, item => GoToDocument((OpenDocument)item.Value!));
    }

    // 링크를 넣는다. 고른 글이 링크의 글이 되고, 주소는 웹 주소를 입력하거나 파일을 고른다.
    void InsertLink()
    {
        var label = _buffer.SelectedText;
        var (start, length) = (_buffer.SelectionStart, _buffer.SelectionLength);
        var root = SearchRoot();
        var folder = _current.Path is { } path ? Path.GetDirectoryName(path)! : root;
        OpenFilePicker("링크 넣기(웹 주소를 입력하거나 파일을 고르세요)", root, (item, typed) =>
        {
            var address = LinkAddress(item, typed.Trim(), folder);
            if (address.Length == 0) return;

            var link = $"[{label}]({address})";
            _buffer.Replace(start, length, link);

            // 링크의 글이 비어 있으면 바로 쓸 수 있게 대괄호 안에 커서를 둔다.
            _buffer.Select(label.Length > 0 ? start + link.Length : start + 1, 0);
            _vim?.AfterExternalEdit(enterInsert: label.Length == 0);
        });
    }

    // 입력한 웹 주소가 먼저이고, 그다음 고른 파일, 없으면 입력한 글 그대로다.
    static string LinkAddress(PickerItem? item, string typed, string documentFolder)
    {
        if (MarkdownLinks.LooksLikeWebAddress(typed)) return typed.StartsWith("www.", StringComparison.OrdinalIgnoreCase) ? "https://" + typed : typed;
        return item?.Value is string file ? MarkdownLinks.AddressFor(file, documentFolder) : typed.Replace(" ", "%20");
    }

    // 링크를 따라간다. 웹 주소는 브라우저로, 파일은 이 창의 문서로, #제목은 그 제목으로 간다. 따라가지 못한 이유가 있으면 돌려준다.
    string? FollowLink(string target)
    {
        if (MarkdownLinks.IsWebAddress(target))
        {
            OpenInBrowser(target);
            return null;
        }

        var (path, anchor) = MarkdownLinks.SplitTarget(target);
        if (path.Length > 0)
        {
            if (_current.Path is not { } current) return "문서를 저장해야 상대 경로 링크를 따라갈 수 있습니다.";

            var folder = Path.GetDirectoryName(current)!;
            string? file;
            try
            {
                file = MarkdownLinks.ResolveFile(path, folder, FileTree.ProjectRoot(folder));
            }
            catch (Exception ex) when (ex is ArgumentException or NotSupportedException or PathTooLongException)
            {
                file = null;
            }
            if (file is null) return $"파일을 찾을 수 없습니다: {path}";
            if (OpenPath(file) is { } problem) return problem;
        }
        return string.IsNullOrEmpty(anchor) ? null : GoToAnchor(anchor);
    }

    string? GoToAnchor(string anchor)
    {
        var text = _buffer.Text;
        var spans = Outline.LineSpans(text);
        var wanted = MarkdownLinks.Slug(anchor);
        foreach (var (line, _) in Outline.Headings(text))
        {
            if (MarkdownLinks.Slug(Outline.HeadingText(text[spans[line].Start..spans[line].End])) != wanted) continue;

            GoTo(spans[line].Start, record: false);
            return null;
        }
        return $"제목을 찾을 수 없습니다: {anchor}";
    }

    // 미리보기에서 누른 링크.
    // 미리보기에서 두 번 누른 글자 앞으로 커서를 옮기고 편집기로 돌아온다.
    void JumpFromPreview(string json)
    {
        using var message = System.Text.Json.JsonDocument.Parse(json);
        var jump = message.RootElement;
        var index = PreviewJump.Caret(_buffer.Text, jump.GetProperty("line").GetInt32(), jump.GetProperty("end").GetInt32(),
            jump.GetProperty("before").GetString() ?? "", jump.GetProperty("after").GetString() ?? "");

        // 따로 띄운 미리보기에서 눌렀으면 글 작성 창을 앞으로 가져온다.
        Activate();
        Editor.Focus();
        GoTo(index);
    }

    void FollowPreviewLink(string target)
    {
        _vim?.RecordJump();
        if (FollowLink(target) is { } problem) ShowNotice(problem);
        else if (!MarkdownLinks.IsWebAddress(target))
        {
            Activate();
            Editor.Focus();
        }
    }
}
