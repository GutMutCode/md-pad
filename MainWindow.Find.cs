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
    Action<PickerItem?, string, bool>? _pickerAccept;
    Func<string, CancellationToken, List<PickerItem>>? _pickerSearch;
    CancellationTokenSource? _pickerWork;

    // 찾기 창을 닫으면 돌아갈 곳. 없으면 편집기다.
    IInputElement? _pickerReturn;
    int _findCurrent = -1;
    int _findOrigin;

    bool IsFindOpen => FindPanel.Visibility == Visibility.Visible;

    bool IsPickerOpen => PickerPanel.Visibility == Visibility.Visible;

    bool _pickerIsPrompt;

    // 문서의 한 곳으로 간다. 접혀 있으면 펴고, Vim이면 Ctrl+O로 돌아올 수 있다.
    void GoTo(int index, bool record = true)
    {
        if (_vim is not null)
        {
            _vim.JumpTo(index, record);
            return;
        }

        Buffer.Folds.Reveal(index);
        Buffer.Select(index, 0);
        Buffer.ScrollIntoView(index);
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
        var selected = Buffer.SelectedText;
        _findOrigin = Buffer.SelectionStart;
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
        Buffer.Highlight(null);
        _vim?.UseSearch(FindInput.Text, show: false);
        Editor.Focus();
    }

    void GoToMatch(int index)
    {
        _findCurrent = index;
        Buffer.Folds.Reveal(index);
        Buffer.Select(index, 0);
        Buffer.ScrollIntoView(index);
        _vim?.AfterExternalEdit(enterInsert: false);
    }

    void UpdateFindResults(bool jumpFromOrigin)
    {
        var query = FindInput.Text;
        var matches = TextSearch.FindAll(Buffer.Text, query);
        if (jumpFromOrigin)
        {
            var target = matches.FindIndex(match => match >= _findOrigin);
            if (matches.Count > 0) GoToMatch(matches[Math.Max(target, 0)]);
            else _findCurrent = -1;
        }

        Buffer.Highlight(query.Length > 0 ? query : null, current: _findCurrent);
        var position = matches.IndexOf(_findCurrent);
        FindCount.Text = query.Length == 0 ? ""
            : matches.Count == 0 ? "없음"
            : position >= 0 ? $"{position + 1}/{matches.Count}"
            : $"{matches.Count}개";
    }

    void FindStep(bool forward)
    {
        var from = _findCurrent >= 0 ? _findCurrent : Buffer.SelectionStart;
        var found = TextSearch.Next(Buffer.Text, FindInput.Text, from, forward, wholeWord: false, out _);
        if (found >= 0) GoToMatch(found);
        UpdateFindResults(jumpFromOrigin: false);
    }

    void ReplaceCurrent()
    {
        var query = FindInput.Text;
        if (query.Length == 0) return;

        if (!TextSearch.FindAll(Buffer.Text, query).Contains(_findCurrent))
        {
            FindStep(forward: true);
            return;
        }

        var at = _findCurrent;
        var replacement = ReplaceInput.Text;
        Buffer.Replace(at, query.Length, replacement);

        // 바꾼 글 뒤에서 다음 곳을 찾는다.
        var found = TextSearch.Next(Buffer.Text, query, at + replacement.Length - 1, forward: true, wholeWord: false, out _);
        _findCurrent = found;
        if (found >= 0) GoToMatch(found);
        UpdateFindResults(jumpFromOrigin: false);
    }

    void ReplaceEverything()
    {
        var query = FindInput.Text;
        var matches = TextSearch.FindAll(Buffer.Text, query);
        if (matches.Count == 0) return;

        // 실행 취소 한 번으로 되돌아오도록 한 묶음으로 바꾼다.
        var replacement = ReplaceInput.Text;
        Buffer.BeginChange();
        for (var i = matches.Count - 1; i >= 0; i--) Buffer.Replace(matches[i], query.Length, replacement);
        Buffer.EndChange();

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
    void OpenPicker(string title, Action<PickerItem?, string> accept, List<PickerItem>? items = null, Func<string, CancellationToken, List<PickerItem>>? search = null) =>
        OpenPicker(title, (item, typed, _) => accept(item, typed), items, search);

    // Shift+Enter 구분이 필요한 찾기 창. shift가 true면 Shift를 누른 채 골랐다.
    void OpenPicker(string title, Action<PickerItem?, string, bool> accept, List<PickerItem>? items = null, Func<string, CancellationToken, List<PickerItem>>? search = null)
    {
        CancelPickerWork();
        _pickerAccept = accept;
        _pickerSearch = search;
        _pickerReturn = IsDashboardOpen ? DashboardPanel : null;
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
        _pickerIsPrompt = false;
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
        if (back?.Focus() != true)
        {
            if (IsDashboardOpen) DashboardPanel.Focus();
            else Editor.Focus();
        }
    }

    void AcceptPicker(bool shift = false)
    {
        var accept = _pickerAccept;
        var item = _picker.SelectedItem;
        var typed = PickerInput.Text;
        ClosePicker();
        accept?.Invoke(item, typed, shift);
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
        // 입력만 받는 창(제목으로 새 노트)에는 후보가 없으므로 개수를 쓰지 않는다.
        PickerCount.Text = _pickerIsPrompt ? "" : _picker.MatchCount > _picker.Results.Count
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
            AcceptPicker(shift: Keyboard.Modifiers.HasFlag(ModifierKeys.Shift));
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
        AcceptPicker(shift: Keyboard.Modifiers.HasFlag(ModifierKeys.Shift));
        e.Handled = true;
    }

    // 파일을 찾을 폴더: 작업 폴더. 지금 문서가 작업 폴더 밖에 있으면 그 문서를 기준으로 고른다(ScopeFor).
    string SearchRoot() => CurrentDocument.Path is { } path ? ScopeFor(Path.GetDirectoryName(path)!) : WorkFolder();

    // 폴더를 읽는 동안에도 창을 먼저 띄운다. 그 사이 입력한 글은 목록이 오면 바로 적용된다.
    void OpenFilePicker(string title, string root, Action<PickerItem?, string> accept) =>
        OpenLoadedPicker($"{title}: {root}",
            token => ProjectFiles.List(root, token).Select(file => new PickerItem(Path.GetRelativePath(root, file), "", file)).ToList(),
            accept);

    // 후보를 뒤에서 모으는 찾기 창.
    async void OpenLoadedPicker(string title, Func<CancellationToken, List<PickerItem>> load, Action<PickerItem?, string> accept)
    {
        OpenPicker(title, accept);
        PickerCount.Text = "읽는 중…";
        var work = new CancellationTokenSource();
        _pickerWork = work;
        try
        {
            var items = await Task.Run(() => load(work.Token), work.Token);
            if (_pickerWork != work) return;

            _picker.SetItems(items);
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
            .Where(file => CurrentDocument.Path is null || !FileTree.SamePath(file, CurrentDocument.Path))
            .Select(file => new PickerItem(Path.GetFileName(file), Path.GetDirectoryName(file) ?? "", file))
            .ToList();
        Pick("최근 파일", items, item => GoToFile((string)item.Value!));
    }

    void PickFolderSearch()
    {
        var root = SearchRoot();
        OpenPicker($"폴더에서 찾기: {root}", (item, typed) =>
        {
            if (GoToHit(item)) _vim?.UseSearch(typed, show: true);
        }, search: (query, token) => ProjectFiles.Search(root, query, MaxFolderSearchHits, token)
            .Select(hit => new PickerItem($"{Path.GetRelativePath(root, hit.Path)}:{hit.Line + 1}  {Shorten(hit.Text)}", "", hit))
            .ToList());
    }

    static string Shorten(string text) => text.Length > MaxHitTextLength ? text[..MaxHitTextLength] + "…" : text;

    void PickHeading()
    {
        var items = Outline.HeadingItems(Buffer.Text);
        var caret = Buffer.SelectionStart;
        var nearest = Math.Max(0, items.FindLastIndex(item => (int)item.Value! <= caret));

        // 고른 제목의 본문이 보이도록 제목을 화면 맨 위에 둔다(Vim의 zt).
        Pick("제목으로 이동", items, item =>
        {
            var start = (int)item.Value!;
            GoTo(start);
            Buffer.ScrollLineTo(start, 0);
        });

        // 지금 있는 구역의 제목에서 시작한다.
        _picker.Select(nearest);
        SyncPickerSelection();
    }

    void PickLine()
    {
        var text = Buffer.Text;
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
        var label = Buffer.SelectedText;
        var (start, length) = (Buffer.SelectionStart, Buffer.SelectionLength);
        var root = SearchRoot();
        var folder = CurrentDocument.Path is { } path ? Path.GetDirectoryName(path)! : root;
        OpenFilePicker("링크 넣기(웹 주소를 입력하거나 파일을 고르세요)", root, (item, typed) =>
        {
            var address = LinkAddress(item, typed.Trim(), folder);
            if (address.Length == 0) return;

            var link = $"[{label}]({address})";
            Buffer.Replace(start, length, link);

            // 링크의 글이 비어 있으면 바로 쓸 수 있게 대괄호 안에 커서를 둔다.
            Buffer.Select(label.Length > 0 ? start + link.Length : start + 1, 0);
            _vim?.AfterExternalEdit(enterInsert: label.Length == 0);
        });
    }

    // 입력한 웹 주소가 먼저이고, 그다음 고른 파일, 없으면 입력한 글 그대로다.
    static string LinkAddress(PickerItem? item, string typed, string documentFolder)
    {
        if (MarkdownLinks.LooksLikeWebAddress(typed)) return typed.StartsWith("www.", StringComparison.OrdinalIgnoreCase) ? "https://" + typed : typed;
        return item?.Value is string file ? MarkdownLinks.AddressFor(file, documentFolder) : typed.Replace(" ", "%20");
    }

    // 노트 루트의 _templates/ 폴더에서 마크다운 템플릿을 골라 현재 커서(Enter) 또는 문서 맨 아래(Shift+Enter)에 넣는다.
    void PickTemplate()
    {
        if (Buffer.ReadOnly)
        {
            ShowNotice("이미지에는 템플릿을 넣을 수 없습니다.");
            return;
        }

        var notesRoot = NotesFolder.Current;
        var templates = Templates.List(notesRoot);
        if (templates.Count == 0)
        {
            var folder = Templates.Folder(notesRoot);
            List<PickerItem> emptyActions =
            [
                new("샘플 템플릿 만들고 바로 넣기 (게임_메모.md)", "_templates/게임_메모.md 생성 후 현재 문서에 삽입", "create-insert", "샘플 생성 게임 메모"),
                new("샘플 템플릿 만들고 편집하기 (게임_메모.md)", "_templates/게임_메모.md 생성 후 편집기로 열기", "create-open", "샘플 생성 편집 게임 메모"),
                new("작품 분석 틀 만들고 바로 넣기 (작품_분석.md)", "_templates/작품_분석.md 생성 후 현재 문서에 삽입", "create-analysis", "작품 분석 생성"),
            ];
            OpenPicker($"템플릿 없음 ({folder}에 .md 파일을 두세요)", (item, _, shift) =>
            {
                if (item?.Value is not string action) return;
                if (CreateSampleTemplate(action == "create-analysis" ? Templates.AnalysisName : Templates.SampleName) is not { } samplePath) return;

                if (action == "create-open")
                {
                    GoToFile(samplePath);
                    return;
                }
                if (Templates.Read(samplePath) is not { } raw)
                {
                    ShowNotice("생성한 샘플 템플릿을 읽을 수 없습니다.");
                    return;
                }
                InsertRenderedTemplate(Templates.Render(raw, DateTime.Now, Buffer.Newline), appendAtBottom: shift);
            }, emptyActions);
            return;
        }

        var items = templates
            .Select(template => new PickerItem(template.Name, template.Preview, template, template.RelativePath))
            .ToList();

        // 아직 없는 기본 템플릿은 고르면 _templates/에 만들고 넣는다. 만든 뒤에는 마음대로 고쳐 쓴다.
        items.AddRange(Templates.BuiltIn
            .Where(name => !templates.Any(template => template.Name.Equals(name, StringComparison.OrdinalIgnoreCase)))
            .Select(name => new PickerItem(name, "기본 템플릿 · 고르면 만들어 넣습니다", name)));
        OpenPicker("템플릿 넣기 · Enter 커서 위치 · Shift+Enter 문서 아래 추가", (item, _, shift) =>
        {
            var path = item?.Value is string name ? CreateSampleTemplate(name) : (item?.Value as TemplateEntry)?.FullPath;
            if (path is null) return;
            if (Templates.Read(path) is not { } raw)
            {
                ShowNotice($"템플릿을 읽을 수 없습니다: {Path.GetFileName(path)}");
                return;
            }
            InsertRenderedTemplate(Templates.Render(raw, DateTime.Now, Buffer.Newline), appendAtBottom: shift);
        }, items);
    }

    string? CreateSampleTemplate(string name = Templates.SampleName)
    {
        try
        {
            var path = Templates.CreateSample(NotesFolder.Ensure(), name);
            PushLater(path);
            if (IsSidebarOpen)
            {
                _sidebar.Tree.Refresh();
                SyncSidebar();
            }
            return path;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            ShowError("샘플 템플릿을 만들 수 없습니다.", ex);
            return null;
        }
    }

    void InsertRenderedTemplate(string rendered, bool appendAtBottom)
    {
        if (!Templates.Insert(Buffer, rendered, appendAtBottom))
        {
            ShowNotice("읽기 전용 문서에는 템플릿을 넣을 수 없습니다.");
            return;
        }
        _vim?.AfterExternalEdit(enterInsert: true);
        Editor.Focus();
    }

    // 링크를 따라간다. 웹 주소는 브라우저로, 파일은 이 창의 문서로, #제목은 그 제목으로 간다. 따라가지 못한 이유가 있으면 돌려준다.
    // from은 링크가 적힌 파일이고, 주지 않으면 지금 문서다.
    string? FollowLink(string target, string? from = null)
    {
        if (MarkdownLinks.IsWebAddress(target))
        {
            OpenInBrowser(target);
            return null;
        }

        var (path, anchor) = MarkdownLinks.SplitTarget(target);
        if (path.Length > 0)
        {
            if ((from ?? CurrentDocument.Path) is not { } current) return "문서를 저장해야 상대 경로 링크를 따라갈 수 있습니다.";

            var folder = Path.GetDirectoryName(current)!;
            string? file;
            try
            {
                file = MarkdownLinks.ResolveFile(path, folder, ScopeFor(folder));
            }
            catch (Exception ex) when (ex is ArgumentException or NotSupportedException or PathTooLongException)
            {
                file = null;
            }
            if (file is null) return $"파일을 찾을 수 없습니다: {path}";
            if (OpenPath(file) is { } problem) return problem;
        }
        else if (from is not null && OpenPath(from) is { } unopened) return unopened;
        return string.IsNullOrEmpty(anchor) ? null : GoToAnchor(anchor);
    }

    string? GoToAnchor(string anchor)
    {
        var text = Buffer.Text;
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

    // 웹 주소는 기본 브라우저로 연다.
    static void OpenInBrowser(string uri)
    {
        if (Uri.TryCreate(uri, UriKind.Absolute, out var target) && (target.Scheme == Uri.UriSchemeHttp || target.Scheme == Uri.UriSchemeHttps))
        {
            System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(target.AbsoluteUri) { UseShellExecute = true });
        }
    }
}
