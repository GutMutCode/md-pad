using System.IO;
using System.Windows;
using System.Windows.Input;
using System.Windows.Threading;

namespace MdPad;

// 장면의 버전(SceneVersions): 지금 글을 버전으로 남기고, 남긴 버전을 오른쪽 칸에 띄워 다른 곳을 칠한다.
public partial class MainWindow
{
    // 나란히 놓고 보는 두 문서. Title은 오른쪽 버전의 장면 제목이다.
    (OpenDocument Left, OpenDocument Right, string Title)? _compare;
    DispatcherTimer? _compareTimer;
    DispatcherTimer? _doneTimer;

    void SaveVersion_Executed(object sender, ExecutedRoutedEventArgs e) => SaveVersion();

    void CompareVersion_Executed(object sender, ExecutedRoutedEventArgs e) => PickVersion();

    void SaveVersion()
    {
        if (CurrentDocument.IsImage) return;
        if (CurrentDocument.Path is not { } source)
        {
            ShowNotice("문서를 저장해야 버전을 남길 수 있습니다.");
            return;
        }
        if (SceneVersions.IsVersion(source))
        {
            ShowNotice("남겨 둔 버전입니다. 원래 글에서 쓰세요.");
            return;
        }

        // 구역만 보기 중에도 문서 전체에서 장면을 찾는다.
        var text = CurrentDocument.State.Document.Text;
        var scene = SceneVersions.SceneAt(text, Buffer.SelectionStart + Buffer.Base);
        try
        {
            var (version, added) = SceneVersions.Save(source, scene.Title, text.Substring(scene.Start, scene.Length), DateTime.Now);
            if (!added)
            {
                ShowDone($"마지막 버전과 같아 새로 남기지 않았습니다: {scene.Title}");
                return;
            }
            PushLater(version.Path);
            RefreshSidebarFiles();
            ShowDone($"버전을 남겼습니다: {scene.Title}");
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            ShowError("버전을 남길 수 없습니다.", ex);
        }
    }

    // 잘 끝난 일을 알린다. 글 쓰는 흐름을 끊지 않게 확인 창을 띄우지 않는다. Vim 모드면 상태 줄에 보인다.
    void ShowDone(string message)
    {
        if (_vim is not null)
        {
            _vim.ShowMessage(message);
            return;
        }
        if (_doneTimer is null)
        {
            _doneTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(3) };
            _doneTimer.Tick += (_, _) =>
            {
                _doneTimer.Stop();
                DonePanel.Visibility = Visibility.Collapsed;
            };
        }
        DoneText.Text = message;
        DonePanel.Visibility = Visibility.Visible;
        _doneTimer.Stop();
        _doneTimer.Start();
    }

    // 남긴 버전을 고르면 오른쪽 칸에 띄운다. 지금 장면의 버전이 먼저 나온다. 버전을 보는 중이면 다른 버전과 견준다.
    void PickVersion()
    {
        if (CurrentDocument is not { IsImage: false, Path: { } path })
        {
            ShowNotice("저장한 문서에서 쓸 수 있습니다.");
            return;
        }
        var source = SceneVersions.SourceOf(path) ?? path;
        var here = SceneVersions.Read(path) is { } shown && SceneVersions.IsVersion(path)
            ? shown.Title
            : SceneVersions.SafeTitle(SceneVersions.SceneAt(CurrentDocument.State.Document.Text, Buffer.SelectionStart + Buffer.Base).Title);

        List<SceneVersion> versions;
        try
        {
            versions = SceneVersions.List(source).Where(version => !FileTree.SamePath(version.Path, path)).ToList();
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            ShowError("버전을 읽을 수 없습니다.", ex);
            return;
        }
        if (versions.Count == 0)
        {
            ShowNotice("견줄 버전이 없습니다. 고쳐 쓰기 전에 Ctrl+Alt+V로 남기세요.");
            return;
        }
        var items = versions
            .OrderBy(version => version.Title == here ? 0 : 1)
            .Select(version => new PickerItem($"{version.Time:MM-dd HH:mm}  {version.Title.Replace('_', ' ')}", version.Title == here ? "이 장면" : "", version.Path))
            .ToList();
        Pick("버전과 견주기", items, item =>
        {
            if (item.Value is string version && CompareWith(version) is { } problem) ShowNotice(problem);
        });
    }

    // 지금 문서의 오른쪽 칸에 버전을 띄우고 다른 곳을 칠한다. 이미 견주는 중이면 그 칸의 버전만 바꾼다. 잘못되면 까닭을 돌려준다.
    string? CompareWith(string versionPath)
    {
        var left = _focused;
        var document = CurrentDocument;
        var right = _compare is { } before ? _editorPanes.FirstOrDefault(pane => pane != left && pane.Document == before.Right) : null;
        string? problem;
        if (right is null) problem = SplitPane(sideBySide: true, versionPath);
        else
        {
            UsePane(right);
            problem = OpenPath(versionPath);
        }

        if (problem is null)
        {
            var title = SceneVersions.Read(versionPath)?.Title ?? SceneVersions.Whole;
            _compare = (document, CurrentDocument, title);
        }
        FocusEditorPane(left);
        RefreshCompare();
        return problem;
    }

    // 두 문서가 다 화면에 있을 때만 칠한다. 하나라도 치우면 그만둔다.
    void RefreshCompare()
    {
        if (_compare is { } pair && _editorPanes.Any(pane => pane.Document == pair.Left) && _editorPanes.Any(pane => pane.Document == pair.Right) && pair.Left != pair.Right)
        {
            var (left, right) = (pair.Left.State.Document.Text, pair.Right.State.Document.Text);
            var isVersion = pair.Left.Path is { } path && SceneVersions.IsVersion(path);
            var (start, length) = isVersion ? (0, left.Length) : SceneVersions.Counterpart(left, pair.Title);
            var (inLeft, inRight) = TextDiff.Changes(left.Substring(start, length), right);
            inLeft = inLeft.Select(change => (change.Start + start, change.Length)).ToList();
            foreach (var pane in _editorPanes) pane.Changes.Show(pane.Document == pair.Left ? inLeft : pane.Document == pair.Right ? inRight : []);
            return;
        }
        _compare = null;
        foreach (var pane in _editorPanes) pane.Changes.Show([]);
    }

    // 고치는 동안에는 잠시 멈췄을 때 다시 맞춘다.
    void RefreshCompareSoon()
    {
        if (_compare is null) return;
        if (_compareTimer is null)
        {
            _compareTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(300) };
            _compareTimer.Tick += (_, _) =>
            {
                _compareTimer.Stop();
                RefreshCompare();
            };
        }
        _compareTimer.Stop();
        _compareTimer.Start();
    }

    // AI가 부른다: 원래 글을 열고 그 장면으로 간 뒤 버전을 나란히 띄운다.
    BridgeResponse BridgeCompare(string? path)
    {
        if (path is null || SceneVersions.SourceOf(path) is not { } source || SceneVersions.Read(path) is not { } version || !File.Exists(path))
            return new BridgeResponse { Ok = false, Error = "남겨 둔 버전 파일이 아닙니다." };

        if (IsPickerOpen) ClosePicker();
        if (IsDashboardOpen) HideDashboard(focusEditor: true);
        if (_compare is { } pair && _editorPanes.FirstOrDefault(pane => pane.Document == pair.Left) is { } left) UsePane(left);
        if ((OpenPath(source) ?? CompareWith(path)) is { } problem) return new BridgeResponse { Ok = false, Error = problem };

        Buffer.Widen();
        GoTo(SceneVersions.Counterpart(Buffer.Text, version.Title).Start, record: false);
        return new BridgeResponse { Ok = true, Path = source, Name = CurrentDocument.Name, Message = $"왼쪽은 지금 글, 오른쪽은 {version.Time:MM-dd HH:mm} 버전입니다. 다른 곳을 칠했습니다." };
    }
}
