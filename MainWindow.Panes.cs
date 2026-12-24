using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Threading;
using ICSharpCode.AvalonEdit;

namespace MdPad;

// 편집 칸(Vim의 창): 한 창 안에서 편집기를 좌우나 위아래로 나눈다(Ctrl+W v, Ctrl+W s, :vs, :sp).
// 칸마다 다른 문서를, 또는 같은 문서를 띄운다. 편집 명령과 찾기는 지금 칸(_focused)을 따른다.
public partial class MainWindow
{
    readonly List<EditorPane> _editorPanes = [];
    EditorPane _focused = null!;
    EditorPane? _previousPane;
    IntPtr _windowHandle;

    // 칸마다 같은 모양으로 보여 주는 설정. 새 칸도 이대로 만든다.
    bool _showLineNumbers;
    bool _showRelativeLineNumbers;
    bool _scaleHeadings;
    bool _hideMarkup;
    bool _showImages;

    // 지금 칸의 편집기와 문서. 편집 명령은 모두 이것을 쓴다.
    TextEditor Editor => _focused.Editor;

    EditorBuffer Buffer => _focused.Buffer;

    OpenDocument CurrentDocument
    {
        get => _focused.Document;
        set => _focused.Document = value;
    }

    EditorPane CreatePane()
    {
        // 줄 번호는 지금 칸이면 Vim의 커서를 기준으로 하고, 다른 칸이면 그 칸의 커서를 기준으로 한다.
        var pane = new EditorPane(shown => shown == _focused ? CaretIndex() + shown.Buffer.Base : shown.Editor.CaretOffset);
        var editor = pane.Editor;
        editor.TextChanged += (_, _) =>
        {
            if (pane == _focused) Editor_TextChanged();
        };
        editor.PreviewKeyDown += Editor_PreviewKeyDown;
        editor.PreviewTextInput += Editor_PreviewTextInput;
        editor.PreviewMouseLeftButtonUp += Editor_PreviewMouseLeftButtonUp;

        // 마우스로 누르거나 Ctrl+W로 옮겨 오면 그 칸이 지금 칸이 된다.
        editor.TextArea.GotKeyboardFocus += (_, _) => UsePane(pane);
        pane.Buffer.NarrowChanged += () =>
        {
            if (pane != _focused) return;
            UpdateTitle();
            QueueVimCursorUpdate();
        };
        editor.TextArea.Caret.PositionChanged += (_, _) =>
        {
            QueueVimCursorUpdate();
            ScheduleSessionSave();
        };
        editor.TextArea.SelectionChanged += (_, _) => QueueVimCursorUpdate();
        editor.TextArea.TextView.VisualLinesChanged += (_, _) => QueueVimCursorUpdate();
        editor.AddHandler(ScrollViewer.ScrollChangedEvent, new ScrollChangedEventHandler((_, _) => QueueVimCursorUpdate()));
        editor.SizeChanged += (_, _) =>
        {
            ApplyZenLayout();
            QueueVimCursorUpdate();
        };

        // 첫 칸은 설정을 읽기 전에 만들어지므로 생성자가 뒤에 맞춘다.
        if (_fontSize > 0) pane.SetFontSize(_fontSize);
        pane.LineNumbers.Set(_showLineNumbers, _showRelativeLineNumbers);
        pane.SetLook(_scaleHeadings, _hideMarkup);
        pane.Images.Resolve = target => ImageFileFor(pane.Document, target);
        pane.Images.Enabled = _showImages;
        if (_theme is { } theme) pane.ApplyTheme(theme);
        if (_windowHandle != IntPtr.Zero) pane.Composition.Attach(_windowHandle);
        _editorPanes.Add(pane);
        return pane;
    }

    // 문서에 적힌 이미지 주소가 가리키는 파일. 문서의 폴더를 기준으로 하고, /로 시작하면 링크처럼 작업 폴더를 기준으로 한다.
    string? ImageFileFor(OpenDocument? document, string target)
    {
        var folder = document?.Path is { } path ? Path.GetDirectoryName(path) : null;
        var fromRoot = folder is not null && (target.StartsWith('/') || target.StartsWith('\\'));
        return MarkdownImages.FilePath(target, folder, fromRoot ? ScopeFor(folder!) : null);
    }

    // pane을 지금 칸으로 삼는다. Vim, 탭, 창 제목, 사이드바가 그 칸의 문서를 따라간다.
    void UsePane(EditorPane pane)
    {
        if (pane == _focused || !_editorPanes.Contains(pane)) return;

        var previous = _focused;
        if (_editorPanes.Contains(previous))
        {
            previous.Composition.Commit();
            previous.VimCursor.Visibility = Visibility.Collapsed;
            previous.ShowRawLine(0);
            if (IsFindOpen) previous.Buffer.Highlight(null);
            _previousPane = previous;
        }

        _focused = pane;
        _vim?.UseEditor(pane.Buffer);
        _documents.Use(pane.Document);
        AfterDocumentShown();
        QueueVimCursorUpdate();
    }

    // 지금 칸으로 삼고 키보드 포커스도 옮긴다. 방금 만든 칸은 화면에 놓인 뒤에야 포커스를 받는다.
    void FocusEditorPane(EditorPane pane)
    {
        UsePane(pane);
        PaneHost.UpdateLayout();
        if (!pane.Editor.Focus()) Dispatcher.BeginInvoke(() => pane.Editor.Focus(), DispatcherPriority.Loaded);
    }

    // 지금 칸이 아닌 칸에 문서를 띄운다.
    static void ShowInPane(EditorPane pane, OpenDocument document)
    {
        pane.Document = document;
        pane.Buffer.Switch(document.State);
    }

    // 칸을 나누었을 때만 칸마다 문서 이름을 보여 준다.
    void UpdatePaneLabels()
    {
        var split = _editorPanes.Count > 1;
        foreach (var pane in _editorPanes) pane.ShowLabel(split, pane == _focused);
        RefreshCompare();
    }

    // Doom Emacs처럼 새 칸은 오른쪽이나 아래에 생기고, 새 칸으로 간다. 새 칸은 지금 문서를 같은 자리에서 띄운다.
    // path가 있으면 새 칸에 그 파일을 연다(:vs 파일).
    string? SplitPane(bool sideBySide, string? path)
    {
        var from = _focused;
        from.Composition.Commit();
        from.Buffer.Remember();
        var pane = CreatePane();
        ShowInPane(pane, from.Document);

        var view = from.View;
        if (view.Parent is SplitGrid grid && grid.SideBySide == sideBySide)
        {
            var half = grid.WeightOf(view) / 2;
            grid.SetWeight(view, half);
            grid.Insert(grid.Items.ToList().IndexOf(view) + 1, pane.View, half);
        }
        else
        {
            var split = new SplitGrid(sideBySide);
            ReplaceInLayout(view, split);
            split.Insert(0, view, 1);
            split.Insert(1, pane.View, 1);
        }

        FocusEditorPane(pane);
        UpdatePaneLabels();
        return path is null ? null : ((IVimHost)this).OpenPath(path);
    }

    // 지금 칸을 닫고 바로 전 칸으로 간다. 칸에 띄운 문서는 닫지 않는다. 마지막 칸이면 false.
    bool ClosePane()
    {
        if (_editorPanes.Count < 2) return false;

        var pane = _focused;
        var order = OrderedPanes();
        var index = order.IndexOf(pane);
        var grid = (SplitGrid)pane.View.Parent;
        grid.Remove(pane.View);
        if (grid.Items.Count == 1)
        {
            var only = grid.Items[0];
            grid.Remove(only);
            ReplaceInLayout(grid, only);
        }

        // 칸을 떼기 전에 다른 칸으로 옮겨야 떼면서 생기는 일(글 바뀜 알림)이 닫는 칸을 지금 칸으로 보지 않는다.
        _editorPanes.Remove(pane);
        var next = _previousPane is { } previous && _editorPanes.Contains(previous) ? previous : order[index > 0 ? index - 1 : 1];
        FocusEditorPane(next);
        pane.Close();
        UpdatePaneLabels();
        return true;
    }

    // 지금 칸만 남긴다(Ctrl+W o). 다른 칸에 띄운 문서는 문서 목록에 남는다. 이미 하나뿐이면 false.
    bool OnlyPane()
    {
        if (_editorPanes.Count < 2) return false;

        foreach (var pane in _editorPanes.Where(pane => pane != _focused).ToList())
        {
            _editorPanes.Remove(pane);
            pane.Close();
        }
        if (_focused.View.Parent is Panel parent) parent.Children.Remove(_focused.View);
        PaneHost.Child = _focused.View;
        _previousPane = null;
        FocusEditorPane(_focused);
        UpdatePaneLabels();
        return true;
    }

    void EqualizePanes() => (PaneHost.Child as SplitGrid)?.Equalize();

    // old가 있던 자리에 replacement를 놓는다.
    void ReplaceInLayout(FrameworkElement old, FrameworkElement replacement)
    {
        if (old.Parent is SplitGrid grid) grid.Replace(old, replacement);
        else PaneHost.Child = replacement;
    }

    // 화면에 놓인 차례(왼쪽에서 오른쪽, 위에서 아래). Ctrl+W w가 이 차례로 돈다.
    List<EditorPane> OrderedPanes()
    {
        var order = new List<EditorPane>();
        void Walk(UIElement element)
        {
            if (element is SplitGrid grid)
            {
                foreach (var item in grid.Items) Walk(item);
            }
            else if (_editorPanes.FirstOrDefault(pane => pane.View == element) is { } pane)
            {
                order.Add(pane);
            }
        }
        if (PaneHost.Child is { } root) Walk(root);
        return order;
    }

    bool FocusPane(char direction)
    {
        var order = OrderedPanes();
        if (order.Count < 2) return false;

        var index = order.IndexOf(_focused);
        var target = direction switch
        {
            'w' => order[(index + 1) % order.Count],
            'W' => order[(index - 1 + order.Count) % order.Count],
            'p' => _previousPane is { } previous && _editorPanes.Contains(previous) ? previous : null,
            _ => Neighbor(direction),
        };
        if (target is null) return false;

        FocusEditorPane(target);
        return true;
    }

    // h j k l 쪽으로 맞닿은 칸. 여럿이면 커서가 있는 높이(좌우로 갈 때)나 가로 자리(위아래로 갈 때)에 가장 가까운 칸이다.
    EditorPane? Neighbor(char direction)
    {
        Rect Bounds(EditorPane pane) => pane.View.TransformToAncestor(PaneHost).TransformBounds(new Rect(pane.View.RenderSize));

        var from = Bounds(_focused);
        var caret = Buffer.CharacterRect(Math.Min(CaretIndex(), Buffer.Text.Length));
        var aim = caret.IsEmpty
            ? new Point(from.Left + from.Width / 2, from.Top + from.Height / 2)
            : Editor.TranslatePoint(new Point(caret.Left, caret.Top + caret.Height / 2), PaneHost);
        var sideways = direction is 'h' or 'l';

        EditorPane? best = null;
        var (bestGap, bestOff) = (double.MaxValue, double.MaxValue);
        foreach (var pane in _editorPanes.Where(pane => pane != _focused))
        {
            var to = Bounds(pane);
            var gap = Math.Round(direction switch
            {
                'h' => from.Left - to.Right,
                'l' => to.Left - from.Right,
                'k' => from.Top - to.Bottom,
                _ => to.Top - from.Bottom,
            });
            var overlaps = sideways ? to.Top < from.Bottom && to.Bottom > from.Top : to.Left < from.Right && to.Right > from.Left;
            if (gap < -1 || !overlaps) continue;

            var off = sideways ? Outside(aim.Y, to.Top, to.Bottom) : Outside(aim.X, to.Left, to.Right);
            if (gap < bestGap || (gap == bestGap && off < bestOff)) (best, bestGap, bestOff) = (pane, gap, off);
        }
        return best;
    }

    static double Outside(double value, double low, double high) => value < low ? low - value : value > high ? value - high : 0;

    void SplitPaneRight_Executed(object sender, ExecutedRoutedEventArgs e) => SplitPane(sideBySide: true, null);

    void SplitPaneDown_Executed(object sender, ExecutedRoutedEventArgs e) => SplitPane(sideBySide: false, null);

    void ClosePane_Executed(object sender, ExecutedRoutedEventArgs e)
    {
        if (!ClosePane()) ShowNotice("마지막 칸은 닫지 않습니다.");
    }

    void OnlyPane_Executed(object sender, ExecutedRoutedEventArgs e) => OnlyPane();

    void EqualizePanes_Executed(object sender, ExecutedRoutedEventArgs e) => EqualizePanes();

    bool IVimHost.IsSplit => _editorPanes.Count > 1;

    string? IVimHost.SplitPane(bool sideBySide, string? path) => SplitPane(sideBySide, path);

    bool IVimHost.FocusPane(char direction) => FocusPane(direction);

    bool IVimHost.ClosePane() => ClosePane();

    bool IVimHost.OnlyPane() => OnlyPane();

    void IVimHost.EqualizePanes() => EqualizePanes();
}
