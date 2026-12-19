using System.Windows;
using System.Windows.Input;
using System.Windows.Threading;

namespace MdPad;

// 단축키를 찾는 두 길: 하고 싶은 일로 찾는 찾기 창과, 키를 누르다 멈추면 다음 키를 알려 주는 안내.
public partial class MainWindow
{
    // 손에 익은 키를 이어 누르는 동안에는 안내가 깜박이지 않을 만큼 기다린다.
    const int KeyHintDelayMilliseconds = 300;

    readonly DispatcherTimer _keyHintTimer = new() { Interval = TimeSpan.FromMilliseconds(KeyHintDelayMilliseconds) };
    string? _keyHintGroup;

    void KeySearch_Executed(object sender, ExecutedRoutedEventArgs e) => OpenKeySearch();

    void ToggleVim_Executed(object sender, ExecutedRoutedEventArgs e)
    {
        VimMenuItem.IsChecked = !VimMenuItem.IsChecked;
        VimMenuItem_Click(sender, e);
    }

    void OpenKeySearch()
    {
        var here = SidebarList.IsKeyboardFocusWithin ? KeyPlace.Sidebar
            : FindPanel.IsKeyboardFocusWithin ? KeyPlace.FindBar
            : PickerPanel.IsKeyboardFocusWithin ? KeyPlace.Picker
            : KeyPlace.Editor;

        // 닫으면 있던 곳으로 돌아간다. 메뉴와 지금 덮어쓸 찾기 창으로는 돌아가지 않는다.
        var back = here == KeyPlace.Picker || MainMenu.IsKeyboardFocusWithin
            ? (IsDashboardOpen ? DashboardPanel : null)
            : Keyboard.FocusedElement;

        // 눌러 가던 키는 그만둔다. 그대로 두면 고른 명령의 첫 키로 이어진다.
        if (_vim?.WaitingFor is not null) _vim.Process(VimMode.EscapeKey);

        OpenPicker(KeyGuide.SearchTitle, (item, _) =>
        {
            if (item?.Value is KeyEntry entry) RunKey(entry, here);
        }, KeyGuide.Items(_vim is not null, here));
        PickerList.ItemTemplate = (DataTemplate)FindResource("KeyRow");
        _pickerReturn = back;
    }

    // 고른 키를 실행한다. 다른 곳에서 쓰는 키는 그곳에서 연 경우에만 실행한다.
    void RunKey(KeyEntry entry, KeyPlace here)
    {
        if (entry.Place == KeyPlace.Sidebar)
        {
            if (here == KeyPlace.Sidebar && KeyGuide.Chars(entry.AlwaysKeys[0]) is { } keys)
            {
                foreach (var c in keys) _sidebar.Process(c);
            }
            return;
        }
        if (entry.Place != KeyPlace.Editor) return;

        if (VimCommand.Visibility == Visibility.Visible) CancelCommandLine();
        if (entry.Command is { } command)
        {
            if (command == OutlineCommands.ShowDashboard)
            {
                command.Execute(null, this);
                return;
            }
            Editor.Focus();
            command.Execute(null, Editor.TextArea);
            return;
        }
        if (IsDashboardOpen) HideDashboard(focusEditor: true);
        Editor.Focus();
        if (_vim is not { } vim || !entry.Runs) return;

        // 입력 모드에서 골랐어도 명령은 Normal에서 실행한다.
        if (vim.State == VimState.Insert) vim.Process(VimMode.EscapeKey);

        var first = entry.VimKeys[0];
        if (first.StartsWith(':'))
        {
            // 문서를 버리는 명령도 있으므로 Enter를 한 번 더 누르게 한다.
            ((IVimHost)this).OpenCommandLine(':');
            VimCommand.Text = KeyGuide.CommandLineText(first);
            VimCommand.CaretIndex = VimCommand.Text.Length;
        }
        else if (KeyGuide.Chars(first) is { } keys)
        {
            foreach (var c in keys) vim.Process(c);
        }
    }

    // 다음 키를 기다리기 시작하면 잠시 뒤에 안내를 띄운다. 이미 띄워 두었으면 다음 단계도 바로 보여 준다.
    void UpdateKeyHint()
    {
        var group = _vim?.WaitingFor;
        if (group == _keyHintGroup) return;

        _keyHintGroup = group;
        _keyHintTimer.Stop();
        if (group is null) KeyHintPanel.Visibility = Visibility.Collapsed;
        else if (KeyHintPanel.Visibility == Visibility.Visible) ShowKeyHint();
        else _keyHintTimer.Start();
    }

    void ShowKeyHint()
    {
        if (_keyHintGroup is not { } group || _vim is null) return;

        KeyHintTitle.Text = $"{KeyGuide.Title(group)}   (Esc 취소)";
        KeyHintList.ItemsSource = KeyGuide.Next(group);

        // 커서가 아래쪽에 있으면 위에 띄워서 고치려는 줄을 가리지 않는다.
        var caret = Buffer.CharacterRect(Math.Min(_vim.Cursor, Buffer.Text.Length));
        KeyHintPanel.VerticalAlignment = !caret.IsEmpty && caret.Top > Editor.ActualHeight / 2 ? VerticalAlignment.Top : VerticalAlignment.Bottom;
        KeyHintPanel.Visibility = Visibility.Visible;
    }
}
