using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;

namespace MdPad;

// 글 폴더의 Git 동기화(GitSync). 창이 앞으로 올 때 받아 오고, 글 폴더의 파일을 저장했으면 글쓰기를 멈췄을 때,
// 다른 창으로 넘어갔을 때, 끝낼 때 커밋해서 올린다. 켤 때는 꺼져 있는 동안 바뀐 글을 올린다. 저장할 때마다 올리면 커밋이 1~2분마다 생겨 기록이 잘게
// 쪼개지므로 저장과 올리기를 떼어 둔다. 파일 메뉴에서 끄고 켜며, 다음 실행에도 기억한다.
public partial class MainWindow
{
    static readonly string GitSyncFile = Path.Combine(DataFolder, "git-sync.txt");

    // 마지막 저장 뒤 이만큼 더 저장이 없으면(글쓰기를 멈췄으면) 올린다.
    static readonly TimeSpan PushDelay = TimeSpan.FromMinutes(5);

    // 다른 창으로 넘어가고 이만큼 돌아오지 않으면 올린다. 잠깐 다른 창을 보고 오는 것으로는 올리지 않는다.
    static readonly TimeSpan LeavePushDelay = TimeSpan.FromMinutes(1);

    // 창이 앞으로 올 때마다 받지 않고, 마지막으로 받은 뒤 이만큼 지났을 때만 받는다.
    static readonly TimeSpan PullInterval = TimeSpan.FromMinutes(2);

    readonly DispatcherTimer _pushTimer = new() { Interval = PushDelay };
    readonly DispatcherTimer _leaveTimer = new() { Interval = LeavePushDelay };
    GitSync? _sync;
    bool _syncOn;
    bool _syncBusy;
    bool _pushPending;
    DateTime _lastPull = DateTime.MinValue;

    void InitSync()
    {
        _syncOn = LoadOnOff(GitSyncFile);
        _sync = GitSync.For(NotesFolder.Current);
        UpdateSyncMenu();
        _pushTimer.Tick += async (_, _) => await PushNow();
        _leaveTimer.Tick += async (_, _) => await PushNow();
        Deactivated += (_, _) =>
        {
            if (SyncActive && _pushPending) _leaveTimer.Start();
        };
        Activated += async (_, _) =>
        {
            // 돌아왔으면 넘어갈 때 잡아 둔 올리기는 그만두고, 글쓰기를 멈췄을 때 올리기로 둔다.
            _leaveTimer.Stop();
            if (DateTime.Now - _lastPull < PullInterval) return;

            // 켜고 처음에는 앱이 꺼져 있는 동안 바뀐 글과 지난번에 못 올린 커밋도 올린다.
            if (_lastPull == DateTime.MinValue) await PushNow();
            else await PullNow();
        };
    }

    bool SyncActive => _syncOn && _sync is not null;

    void UpdateSyncMenu()
    {
        SyncMenuItem.IsChecked = SyncActive;
        SyncMenuItem.IsEnabled = _sync is not null;
        SyncNowMenuItem.IsEnabled = _sync is not null;
        SyncMenuItem.ToolTip = _sync is null
            ? $"글 폴더({NotesFolder.Current})가 원격 저장소(origin)가 있는 Git 저장소일 때 쓸 수 있습니다."
            : $"{_sync.Folder}를 Git 원격 저장소와 맞춥니다.";
    }

    void SyncToggle_Click(object sender, RoutedEventArgs e)
    {
        _syncOn = !_syncOn;
        SaveSetting(GitSyncFile, _syncOn ? "on" : "off");
        UpdateSyncMenu();
        _vim?.ShowMessage(_syncOn ? "글 폴더를 Git으로 자동 동기화합니다." : "Git 자동 동기화를 껐습니다.");
        if (SyncActive) _ = PushNow();
    }

    async void SyncNow_Click(object sender, RoutedEventArgs e)
    {
        // 메뉴로 부르면 꺼져 있어도 한 번 맞춘다.
        if (_sync is null) return;
        await PushNow(force: true);
    }

    // 글 폴더 안의 파일을 저장하거나 만들거나 옮기거나 지웠다. 이런 일이 PushDelay 동안 멈추면 올린다.
    void PushLater(string path)
    {
        if (!SyncActive || !_sync!.Contains(path)) return;
        _pushPending = true;
        _pushTimer.Stop();
        _pushTimer.Start();
    }

    async Task PullNow()
    {
        if (!SyncActive || _syncBusy) return;
        _syncBusy = true;
        try
        {
            var sync = _sync!;
            var changed = await Task.Run(sync.Pull);
            _lastPull = DateTime.Now;
            if (changed) AfterPulled("다른 컴퓨터에서 고친 글을 받았습니다.");
        }
        catch (Exception ex)
        {
            ReportSyncError(ex);
        }
        finally
        {
            _syncBusy = false;
        }
    }

    async Task PushNow(bool force = false)
    {
        _pushTimer.Stop();
        _leaveTimer.Stop();
        if (_sync is null || (!_syncOn && !force)) return;
        if (_syncBusy)
        {
            // 받는 중이면 끝난 뒤에 다시 한다. 메뉴로 직접 부른 동기화는 그렇다고 알린다.
            if (force) _vim?.ShowMessage("받는 중입니다. 끝나면 바로 맞춥니다.");
            await Task.Delay(TimeSpan.FromSeconds(force ? 1 : 5));
            if (force || _pushPending) await PushNow(force);
            return;
        }
        _syncBusy = true;
        _pushPending = false;
        try
        {
            var sync = _sync;
            var files = await Task.Run(sync.CommitAndPush);
            _lastPull = DateTime.Now;
            AfterPulled(files.Count > 0 ? $"글 {files.Count}개를 올렸습니다." : "Git 원격 저장소와 맞췄습니다.");
        }
        catch (Exception ex)
        {
            _pushPending = true;
            ReportSyncError(ex, asked: force);
        }
        finally
        {
            _syncBusy = false;
        }
    }

    // 받은 글로 열린 문서를 다시 읽고, 사이드바도 새로 고친다.
    void AfterPulled(string message)
    {
        var skipped = ReloadChangedDocuments();
        if (IsSidebarOpen)
        {
            _sidebar.Tree.Refresh();
            SyncSidebar();
        }
        _vim?.ShowMessage(skipped.Count == 0 ? message : $"{message} 고치는 중인 {string.Join(", ", skipped)}은 다시 읽지 않았습니다.");
    }

    // 글 폴더에서 파일이 바뀐 문서를 다시 읽는다. 고치는 중인 문서는 글을 잃지 않도록 그대로 두고 이름을 돌려준다.
    List<string> ReloadChangedDocuments() =>
        ReloadChanged(document => document.Path is { } path && _sync?.Contains(path) == true).Skipped;

    // wanted가 고른 문서 가운데 파일이 바뀐 것을 다시 읽는다. 다시 읽은 문서와, 고치는 중이라 그대로 둔 문서의 이름을 돌려준다.
    (List<OpenDocument> Reloaded, List<string> Skipped) ReloadChanged(Func<OpenDocument, bool> wanted)
    {
        var reloaded = new List<OpenDocument>();
        var skipped = new List<string>();
        foreach (var document in _documents.Items.ToList())
        {
            if (document.IsImage || !wanted(document) || document.Path is not { } path || !File.Exists(path)) continue;

            string? text;
            try
            {
                text = TextFile.Read(path);
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
                continue;
            }
            if (text is null || document.IsSavedAs(text)) continue;
            if (document.IsDirty || (document == CurrentDocument && _focused.Composition.IsComposing))
            {
                skipped.Add(document.Name);
                continue;
            }

            var showing = _editorPanes.Where(pane => pane.Document == document).ToList();
            var savedViews = showing
                .Select(pane => (Pane: pane, Caret: pane.Editor.CaretOffset, Scroll: pane.Editor.VerticalOffset))
                .ToList();
            foreach (var pane in showing) pane.Buffer.ShowEverything();
            document.State.ClosedFolds.Clear();
            document.State.NarrowRange = null;
            document.State.Marks.Clear();

            document.State.Document.Text = text;
            document.State.Document.UndoStack.ClearAll();

            var length = document.State.Document.TextLength;
            if (savedViews.Count > 0)
            {
                foreach (var item in savedViews)
                {
                    item.Pane.Editor.CaretOffset = Math.Min(item.Caret, length);
                    item.Pane.Editor.ScrollToVerticalOffset(item.Scroll);
                }
            }
            else
            {
                document.State.Caret = Math.Min(document.State.Caret, length);
            }

            if (document == CurrentDocument) _vim?.AfterDocumentSwitch();

            document.Newline = text.Contains("\r\n") ? "\r\n" : "\n";
            document.SavedText = document.State.Document.Text;
            document.BaseHash = RecoveryStore.Hash(text);
            document.Recovery.Clear();
            _externalSkippedHashes.Remove(document);
            reloaded.Add(document);
        }

        if (reloaded.Count > 0)
        {
            UpdateTitle();
            UpdateVimStatus();
        }
        return (reloaded, skipped);
    }

    // 합치지 못한 것은 직접 해결해야 하므로, 메뉴로 직접 부른 동기화의 실패와 함께 창으로 알린다.
    // 오프라인 같은 일시적인 실패는 Vim 상태 줄에만 쓰고, 다음 동기화 때 다시 해 본다.
    void ReportSyncError(Exception ex, bool asked = false)
    {
        var message = ex is GitSyncException ? ex.Message : $"Git 동기화를 하지 못했습니다: {ex.Message}";
        if (asked || ex is GitSyncException { IsConflict: true }) MessageBox.Show(this, message, AppName, MessageBoxButton.OK, MessageBoxImage.Warning);
        else _vim?.ShowMessage(message);
    }

    // 끝낼 때 올리는 데 기다리는 가장 긴 시간. 넘으면 닫고, 올리지 못한 커밋은 다음 동기화 때 올라간다.
    static readonly TimeSpan ClosingPushLimit = TimeSpan.FromSeconds(20);

    // 끝내며 올리는 중이다. 이때 다시 닫으라고 하면 기다리지 않고 닫는다.
    bool _closingPush;

    // 끝내며 올리기를 마쳤다. 다음 닫기는 묻지도 올리지도 않고 그대로 닫는다.
    bool _closingPushDone;

    TaskCompletionSource? _closingSkip;

    // 창을 닫기 전에 올리지 않은 저장을 올린다. 올릴 것이 있으면 창을 덮어 올리는 중임을 보여 주고
    // 지금 닫기는 미룬다(true). 화면을 멈추지 않고 올린 뒤 스스로 닫는다.
    bool PushBeforeClosing()
    {
        if (!SyncActive || !_pushPending) return false;
        _pushTimer.Stop();
        _leaveTimer.Stop();
        _closingPush = true;
        WindowContent.IsEnabled = false;
        ClosingOverlay.Visibility = Visibility.Visible;
        ClosingSkip.Focus();
        _ = FinishClosingAsync(_sync!);
        return true;
    }

    async Task FinishClosingAsync(GitSync sync)
    {
        _closingSkip = new TaskCompletionSource();
        var push = Task.Run(sync.CommitAndPush);
        var finished = await Task.WhenAny(push, _closingSkip.Task, Task.Delay(ClosingPushLimit));
        if (finished == push && push.Exception?.InnerException is { } error)
        {
            // 못 올린 까닭을 잠깐 보여 주고 닫는다. 커밋은 남아 있으므로 다음에 켤 때 올라간다.
            ClosingTitle.Text = "글을 올리지 못했습니다";
            ClosingDetail.Text = $"{error.Message}\n다음에 켤 때 다시 올립니다.";
            await Task.WhenAny(_closingSkip.Task, Task.Delay(TimeSpan.FromSeconds(3)));
        }
        _closingPushDone = true;
        Close();
    }

    void ClosingSkip_Click(object sender, RoutedEventArgs e) => _closingSkip?.TrySetResult();

    // OnClosing에서 부른다. 이번 닫기를 그대로 두면 false, 이 클래스가 맡았으면 true(닫기를 미룸).
    bool HandleClosingDuringPush(System.ComponentModel.CancelEventArgs e)
    {
        if (_closingPushDone) return false;
        if (!_closingPush) return false;
        // 올리는 중에 다시 닫으라고 하면 기다리지 않는다.
        _closingSkip?.TrySetResult();
        e.Cancel = true;
        return true;
    }

    // 사용자가 고른 글 폴더. 비어 있으면 문서 폴더의 MdPad다.
    static readonly string NotesFolderFile = Path.Combine(DataFolder, "notes-folder.txt");

    static void LoadNotesFolder()
    {
        try
        {
            var saved = File.ReadAllText(NotesFolderFile).Trim();
            NotesFolder.Chosen = saved.Length > 0 ? saved : null;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            // 고른 적이 없으면 기본 글 폴더다.
        }
    }

    // 파일 메뉴의 "Git 동기화 설정..."과 Ctrl+,(설정).
    void OpenSettings_Executed(object sender, System.Windows.Input.ExecutedRoutedEventArgs e) => ShowSyncSetup();

    // 파일 메뉴의 "Git 동기화 설정...". 터미널 없이 글 폴더를 고르고 원격 저장소와 잇는다(GitSetup).
    async void ShowSyncSetup()
    {
        var author = GitSetup.Identity(NotesFolder.Current);
        var folder = new TextBox { Text = NotesFolder.Current, Margin = new Thickness(0, 0, 0, 8) };
        var remote = new TextBox { Text = GitSetup.Remote(NotesFolder.Current) ?? "", Margin = new Thickness(0, 0, 0, 8), ToolTip = "예: https://github.com/이름/notes.git" };
        var name = new TextBox { Text = author.Name, Margin = new Thickness(0, 0, 0, 8) };
        var email = new TextBox { Text = author.Email, Margin = new Thickness(0, 0, 0, 8) };
        var choose = new Button { Content = "고르기(_B)...", Margin = new Thickness(8, 0, 0, 8), Padding = new Thickness(8, 0, 8, 0) };
        choose.Click += (_, _) =>
        {
            var dialog = new Microsoft.Win32.OpenFolderDialog { Title = "글 폴더 고르기", InitialDirectory = Directory.Exists(folder.Text) ? folder.Text : "" };
            if (dialog.ShowDialog() == true) folder.Text = dialog.FolderName;
        };

        var grid = new Grid();
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        void Row(int row, string label, UIElement field, UIElement? extra = null)
        {
            grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            var text = new TextBlock { Text = label, Margin = new Thickness(0, 3, 12, 8) };
            Grid.SetRow(text, row);
            Grid.SetRow(field, row);
            Grid.SetColumn(field, 1);
            grid.Children.Add(text);
            grid.Children.Add(field);
            if (extra is null) return;
            Grid.SetRow(extra, row);
            Grid.SetColumn(extra, 2);
            grid.Children.Add(extra);
        }
        Row(0, "글 폴더", folder, choose);
        Row(1, "원격 저장소", remote);
        Row(2, "이름", name);
        Row(3, "이메일", email);

        var ok = new Button { Content = "설정", IsDefault = true, MinWidth = 80, Margin = new Thickness(0, 0, 8, 0) };
        var cancel = new Button { Content = "취소", IsCancel = true, MinWidth = 80 };
        var buttons = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 12, 0, 0) };
        buttons.Children.Add(ok);
        buttons.Children.Add(cancel);
        var panel = new StackPanel { Margin = new Thickness(16) };
        panel.Children.Add(new TextBlock { Text = "글 폴더를 Git 원격 저장소와 이어 여러 컴퓨터에서 같은 글을 씁니다.", Margin = new Thickness(0, 0, 0, 12) });
        panel.Children.Add(grid);
        panel.Children.Add(new TextBlock
        {
            Text = "주소를 비워 두면 글 폴더만 바꿉니다. 글 폴더가 비어 있으면 원격 저장소의 글을 받아 오고, 글이 있으면 그 글을 원격 저장소에 올립니다. 비공개 저장소는 미리 로그인해 두어야 합니다.",
            TextWrapping = TextWrapping.Wrap,
            Foreground = (System.Windows.Media.Brush)FindResource("MutedBrush"),
        });
        panel.Children.Add(buttons);

        // 폭을 정해 두어 긴 경로가 창을 넓히지 않게 한다. 칸 안에서 경로가 길면 칸 안에서 굴러간다.
        // 색은 본 창의 테마를 그대로 쓴다. 본 창의 리소스(테마 색과 입력 칸 모양)를 이 창에도 잇는다.
        var window = new Window
        {
            Title = "Git 동기화 설정",
            Content = panel,
            Owner = this,
            Width = 640,
            SizeToContent = SizeToContent.Height,
            ResizeMode = ResizeMode.NoResize,
            WindowStartupLocation = WindowStartupLocation.CenterOwner,
            ShowInTaskbar = false,
            FontFamily = new System.Windows.Media.FontFamily("Segoe UI, Malgun Gothic"),
        };
        window.Resources.MergedDictionaries.Add(Resources);
        window.SetResourceReference(BackgroundProperty, "PanelBrush");
        window.SetResourceReference(ForegroundProperty, "ForegroundBrush");
        foreach (var button in new[] { choose, ok, cancel })
        {
            button.SetResourceReference(BackgroundProperty, "BackgroundBrush");
            button.SetResourceReference(ForegroundProperty, "ForegroundBrush");
            button.SetResourceReference(BorderBrushProperty, "LineBrush");
            button.Padding = new Thickness(10, 3, 10, 3);
        }
        window.SourceInitialized += (_, _) => SetTitleBar(window, _theme);
        ok.Click += (_, _) => window.DialogResult = true;
        window.Loaded += (_, _) => remote.Focus();
        if (window.ShowDialog() != true) return;

        if (await ApplySyncSetup(folder.Text, remote.Text, name.Text, email.Text) is { } problem)
            MessageBox.Show(this, problem, AppName, MessageBoxButton.OK, MessageBoxImage.Warning);
    }

    // 글 폴더를 바꾸고, 주소가 있으면 원격 저장소와 잇는다. 문제가 있으면 그 이유를 돌려준다(없으면 null).
    async Task<string?> ApplySyncSetup(string folder, string remote, string name, string email)
    {
        folder = folder.Trim();
        if (folder.Length == 0) return "글 폴더를 고르세요.";
        folder = FileTree.Normalize(Environment.ExpandEnvironmentVariables(folder));
        // 기본 자리를 고르면 따로 기억하지 않는다.
        var chosen = string.Equals(folder, FileTree.Normalize(NotesFolder.Standard), StringComparison.OrdinalIgnoreCase) ? null : folder;

        string message;
        if (remote.Trim().Length == 0)
        {
            message = $"글 폴더를 {folder}로 바꿨습니다.";
        }
        else
        {
            _vim?.ShowMessage("Git 동기화를 준비하는 중...");
            _syncBusy = true;
            try
            {
                var outcome = await Task.Run(() => GitSetup.Prepare(folder, remote, name, email));
                message = outcome switch
                {
                    GitSetup.Outcome.Cloned => $"원격 저장소의 글을 {folder}로 받았습니다. 이제 자동으로 동기화합니다.",
                    GitSetup.Outcome.Created => $"{folder}의 글을 원격 저장소에 올렸습니다. 이제 자동으로 동기화합니다.",
                    _ => $"{folder}를 원격 저장소와 이었습니다. 이제 자동으로 동기화합니다.",
                };
            }
            catch (Exception ex)
            {
                return ex is GitSyncException ? ex.Message : $"Git 동기화를 준비하지 못했습니다: {ex.Message}";
            }
            finally
            {
                _syncBusy = false;
            }
        }

        NotesFolder.Chosen = chosen;
        SaveSetting(NotesFolderFile, chosen ?? "");
        NotesFolder.Ensure();
        _sync = GitSync.For(NotesFolder.Current);
        if (_sync is not null && !_syncOn)
        {
            _syncOn = true;
            SaveSetting(GitSyncFile, "on");
        }
        UpdateSyncMenu();
        if (IsSidebarOpen) OpenNotesFolder();
        UpdateFileWatch();
        _vim?.ShowMessage(message);
        return null;
    }
}
