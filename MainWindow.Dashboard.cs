using System.IO;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;

namespace MdPad;

// 앱을 처음 켰을 때 보여 주는 Doom Emacs 스타일 시작 대시보드.
// 빠른 실행(지난 세션 이어하기·오늘 노트·새 노트·파일 찾기·글 폴더·빈 문서·단축키·종료)과 최근 파일 목록을
// 키보드(↑↓/j k, Enter, 단축 글자, 1~8, Esc)와 마우스로 바로 고를 수 있다.
public partial class MainWindow
{
    List<DashboardItem> _dashboardItems = [];
    readonly List<Border> _dashboardRows = [];
    int _dashboardSelected;

    bool IsDashboardOpen => DashboardPanel.Visibility == Visibility.Visible;

    void ShowDashboard_Executed(object sender, ExecutedRoutedEventArgs e) => ShowDashboard();

    void RestoreSavedSession_Executed(object sender, ExecutedRoutedEventArgs e) => RestoreSavedSession();

    void ShowDashboard()
    {
        RefreshDashboard();
        DashboardPanel.Visibility = Visibility.Visible;
        SelectDashboard(0);
        UpdateDashboardLayout();
        if (!DashboardPanel.Focus())
            Dispatcher.BeginInvoke(() => { if (IsDashboardOpen) DashboardPanel.Focus(); }, DispatcherPriority.Loaded);
        UpdateTitle();
    }

    void HideDashboard(bool focusEditor = false)
    {
        if (!IsDashboardOpen) return;
        DashboardPanel.Visibility = Visibility.Collapsed;
        if (focusEditor) Editor.Focus();
        UpdateTitle();
    }

    // 대시보드에서 '지난 세션 이어하기'로 복원할 수 있는 지난 세션(존재하는 파일이 하나 이상일 때).
    Session? RestorableSession()
    {
        var saved = _pendingSession ?? Session.Load(SessionFile);
        if (saved is null) return null;
        var (existing, _) = saved.Existing();
        return existing.Documents.Count == 0 ? null : saved;
    }

    void RestoreSavedSession()
    {
        var saved = RestorableSession();
        if (saved is null)
        {
            ShowNotice("복원할 지난 세션이 없습니다.");
            return;
        }
        _pendingSession = null;
        HideDashboard();
        RestoreSessionDocuments(saved);
    }

    void RefreshDashboard()
    {
        var notes = FileTree.Normalize(NotesFolder.Ensure());
        var today = DashboardFormatting.TodayLabel(DateTime.Today);
        var todayPath = NotesFolder.DailyNote(notes, DateTime.Today);
        var todayFile = Path.GetRelativePath(notes, todayPath).Replace(Path.DirectorySeparatorChar, '/');
        DashboardSubtitle.Text = $"{today}  ·  {DashboardFormatting.ShortenHome(notes)}";

        var actions = new List<DashboardItem>();
        if (RestorableSession() is { } saved)
        {
            var (existing, _) = saved.Existing();
            var summary = DashboardFormatting.SessionSummary(existing);
            actions.Add(new DashboardItem(
                "restore-session", 'r', "\uF1DA", "orange",
                "지난 세션 이어하기", summary, "r",
                RestoreSavedSession));
        }

        actions.AddRange([
            new DashboardItem(
                "today-note", 'd', "\uF073", "teal",
                "오늘 노트 열기", todayFile, "Ctrl+Alt+D",
                OpenTodayNote),
            new DashboardItem(
                "new-note", 'n', "\uF044", "green",
                "제목으로 새 노트", "", "Ctrl+Alt+M",
                NewNote),
            new DashboardItem(
                "find-file", 'f', "\uF002", "blue",
                "파일 찾기", "", "Ctrl+P",
                PickFile),
            new DashboardItem(
                "open-notes-folder", 'o', "\uF07C", "yellow",
                "글 폴더 열기", "", "Ctrl+Alt+N",
                OpenNotesFolder),
            new DashboardItem(
                "blank-document", 'e', "\uF15B", "muted",
                "빈 문서로 시작", "", "Ctrl+N",
                () => HideDashboard(focusEditor: true)),
            new DashboardItem(
                "key-search", '?', "\uF059", "purple",
                "단축키 찾기", "", "F1",
                OpenKeySearch),
            // 앱을 켜자마자 바로 끌 수 있다. 저장 안 한 글 확인과 Git 올리기는 Alt+F4와 같은 길로 간다.
            new DashboardItem(
                "quit", 'q', "\uF011", "red",
                "MdPad 종료", "", "q",
                Close),
        ]);

        var recent = _recentFiles.Existing().Take(8).Select((fullPath, index) =>
        {
            var name = Path.GetFileName(fullPath);
            var icon = FileIcons.For(name, isDirectory: false, isExpanded: false);
            var folderLabel = DashboardFormatting.FolderLabel(fullPath, notes);
            var digit = (char)('1' + index);
            return new DashboardItem(
                $"recent-{index + 1}", digit, icon.Glyph, icon.Color,
                name, folderLabel, $"{index + 1}",
                () => { if (GoToFile(fullPath)) Editor.Focus(); });
        }).ToList();

        _dashboardItems = [.. actions, .. recent];
        _dashboardRows.Clear();
        DashboardActionsPanel.Children.Clear();
        DashboardRecentPanel.Children.Clear();

        for (var i = 0; i < actions.Count; i++)
        {
            var row = CreateDashboardRow(actions[i], i);
            _dashboardRows.Add(row);
            DashboardActionsPanel.Children.Add(row);
        }
        for (var offset = 0; offset < recent.Count; offset++)
        {
            var index = actions.Count + offset;
            var row = CreateDashboardRow(recent[offset], index);
            _dashboardRows.Add(row);
            DashboardRecentPanel.Children.Add(row);
        }

        DashboardRecentPanel.Visibility = recent.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
        DashboardEmptyRecent.Visibility = recent.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
        _dashboardSelected = _dashboardItems.Count == 0 ? 0 : Math.Min(_dashboardSelected, _dashboardItems.Count - 1);
        SyncDashboardSelection();
    }

    Border CreateDashboardRow(DashboardItem item, int index)
    {
        var icon = new TextBlock
        {
            Text = item.Glyph,
            Width = 22,
            TextAlignment = TextAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center,
            FontFamily = WritingFont,
            FontSize = 13,
            Margin = new Thickness(0, 0, 8, 0),
        };
        ThemeColor.SetForeground(icon, item.GlyphColor);

        var title = new TextBlock
        {
            Text = item.Title,
            VerticalAlignment = VerticalAlignment.Center,
            FontFamily = WritingFont,
            FontSize = 13,
            TextTrimming = TextTrimming.CharacterEllipsis,
        };
        title.SetResourceReference(TextBlock.ForegroundProperty, "ForegroundBrush");

        var detail = new TextBlock
        {
            Text = item.Detail,
            VerticalAlignment = VerticalAlignment.Center,
            FontFamily = WritingFont,
            FontSize = 11,
            Margin = new Thickness(8, 0, 8, 0),
            TextTrimming = TextTrimming.CharacterEllipsis,
            Visibility = string.IsNullOrEmpty(item.Detail) ? Visibility.Collapsed : Visibility.Visible,
        };
        detail.SetResourceReference(TextBlock.ForegroundProperty, "MutedBrush");

        var shortcut = new TextBlock
        {
            Text = item.Shortcut,
            VerticalAlignment = VerticalAlignment.Center,
            HorizontalAlignment = HorizontalAlignment.Right,
            FontFamily = WritingFont,
            FontSize = 11,
            Margin = new Thickness(8, 0, 0, 0),
        };
        shortcut.SetResourceReference(TextBlock.ForegroundProperty, "MutedBrush");

        var grid = new Grid();
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        Grid.SetColumn(icon, 0);
        Grid.SetColumn(title, 1);
        Grid.SetColumn(detail, 2);
        Grid.SetColumn(shortcut, 3);
        grid.Children.Add(icon);
        grid.Children.Add(title);
        grid.Children.Add(detail);
        grid.Children.Add(shortcut);

        var row = new Border
        {
            Height = 30,
            Padding = new Thickness(10, 0, 10, 0),
            Margin = new Thickness(0, 1, 0, 1),
            CornerRadius = new CornerRadius(6),
            Background = Brushes.Transparent,
            Cursor = Cursors.Hand,
            Child = grid,
        };
        AutomationProperties.SetAutomationId(row, $"DashboardItem_{item.Id}");
        AutomationProperties.SetName(row, item.Title);
        row.MouseEnter += (_, _) => SelectDashboard(index);
        row.MouseLeftButtonUp += (_, _) =>
        {
            SelectDashboard(index);
            ActivateDashboardSelected();
        };
        return row;
    }

    void SelectDashboard(int index)
    {
        if (_dashboardItems.Count == 0) return;
        _dashboardSelected = Math.Clamp(index, 0, _dashboardItems.Count - 1);
        SyncDashboardSelection();
    }

    void ActivateDashboardSelected()
    {
        if (_dashboardSelected < 0 || _dashboardSelected >= _dashboardItems.Count) return;
        _dashboardItems[_dashboardSelected].Action();
    }

    void SyncDashboardSelection()
    {
        var selectionBrush = TryFindResource("DashboardSelectionBrush") as Brush ?? Brushes.Transparent;
        for (var i = 0; i < _dashboardRows.Count; i++)
        {
            _dashboardRows[i].Background = i == _dashboardSelected ? selectionBrush : Brushes.Transparent;
        }
        if (_dashboardSelected >= 0 && _dashboardSelected < _dashboardRows.Count)
        {
            _dashboardRows[_dashboardSelected].BringIntoView();
        }
    }

    void UpdateDashboardLayout()
    {
        if (!IsDashboardOpen) return;
        var viewportWidth = DashboardPanel.ViewportWidth > 0 ? DashboardPanel.ViewportWidth : DashboardPanel.ActualWidth;
        var viewportHeight = DashboardPanel.ViewportHeight > 0 ? DashboardPanel.ViewportHeight : DashboardPanel.ActualHeight;
        if (viewportWidth <= 0) return;

        var columnWidth = Math.Min(520, Math.Max(240, viewportWidth - 56));
        DashboardColumn.Width = columnWidth;
        DashboardColumn.Measure(new Size(columnWidth, double.PositiveInfinity));
        var contentHeight = DashboardColumn.DesiredSize.Height;
        var topPadding = Math.Max(32, Math.Round((viewportHeight - contentHeight) * 0.42));
        DashboardColumn.Margin = new Thickness(28, topPadding, 28, 32);
    }

    void DashboardPanel_SizeChanged(object sender, SizeChangedEventArgs e) => UpdateDashboardLayout();

    void DashboardPanel_PreviewKeyDown(object sender, KeyEventArgs e)
    {
        if (!IsDashboardOpen) return;

        var modifiers = Keyboard.Modifiers;
        if ((modifiers & (ModifierKeys.Control | ModifierKeys.Alt | ModifierKeys.Windows)) != 0) return;

        var key = RealKey(e);
        switch (key)
        {
            case Key.Escape:
                HideDashboard(focusEditor: true);
                e.Handled = true;
                return;
            case Key.Return:
            case Key.Space:
                ActivateDashboardSelected();
                e.Handled = true;
                return;
            case Key.Down:
                SelectDashboard(_dashboardSelected + 1);
                e.Handled = true;
                return;
            case Key.Up:
                SelectDashboard(_dashboardSelected - 1);
                e.Handled = true;
                return;
            case Key.Home:
                SelectDashboard(0);
                e.Handled = true;
                return;
            case Key.End:
                SelectDashboard(_dashboardItems.Count - 1);
                e.Handled = true;
                return;
        }

        // 한글 입력 상태에서도 물리 키로 이동과 빠른 실행 키를 받는다.
        var typed = VimMode.ToChar(key, (modifiers & ModifierKeys.Shift) != 0);
        if (typed == '\0') return;

        switch (typed)
        {
            case 'j':
                SelectDashboard(_dashboardSelected + 1);
                e.Handled = true;
                return;
            case 'k':
                SelectDashboard(_dashboardSelected - 1);
                e.Handled = true;
                return;
            case 'g':
                SelectDashboard(0);
                e.Handled = true;
                return;
            case 'G':
                SelectDashboard(_dashboardItems.Count - 1);
                e.Handled = true;
                return;
            case 'l':
                ActivateDashboardSelected();
                e.Handled = true;
                return;
            default:
                var match = _dashboardItems.FindIndex(item => item.Key == typed);
                if (match >= 0)
                {
                    SelectDashboard(match);
                    ActivateDashboardSelected();
                    e.Handled = true;
                }
                return;
        }
    }
}
