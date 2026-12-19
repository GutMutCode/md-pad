using System.IO;
using System.Windows;

namespace MdPad;

// 끝낼 때의 문서, 커서, 사이드바, 집중 모드, 창의 자리를 저장했다가 다음에 켤 때 다시 연다.
public partial class MainWindow
{
    static readonly string SessionFile = Path.Combine(DataFolder, "session.json");

    readonly System.Windows.Threading.DispatcherTimer _sessionTimer = new() { Interval = TimeSpan.FromSeconds(1) };
    string? _savedSession;
    Session? _pendingSession;
    bool _restoringSession;

    Session CurrentSession()
    {
        var saved = _documents.Items.Where(document => document.Path is not null).ToList();
        var index = saved.IndexOf(CurrentDocument);

        // 전체 화면 집중 모드는 창을 최대화하므로 들어가기 전의 창을 기억한다. 최대화한 창은 최대화를 풀었을 때의 자리를 기억한다.
        var state = _isZen && _isZenFullscreen ? _windowStateBeforeZen : WindowState;
        var bounds = WindowState == WindowState.Normal ? new Rect(Left, Top, Width, Height) : RestoreBounds;
        return new Session
        {
            Documents = saved.Select(document => new SessionDocument(document.Path!, document == CurrentDocument ? Editor.CaretOffset : document.State.Caret)).ToList(),
            Current = index >= 0 ? index : null,
            // 집중 모드는 사이드바를 닫으므로, 나갈 때 다시 열 사이드바를 기억한다.
            SidebarOpen = _isZen ? _sidebarBeforeZen : IsSidebarOpen,
            Zen = _isZen,
            ZenFullscreen = _isZen && _isZenFullscreen,
            Window = bounds.IsEmpty ? null : new SessionWindow(bounds.Left, bounds.Top, bounds.Width, bounds.Height, state == WindowState.Maximized),
        };
    }

    // 커서를 옮길 때마다 쓰지 않도록 잠시 모았다가 쓴다. 갑자기 꺼져도 열려 있던 문서는 남는다.
    void ScheduleSessionSave()
    {
        if (_restoringSession) return;
        _sessionTimer.Stop();
        _sessionTimer.Start();
    }

    void SaveSession()
    {
        _sessionTimer.Stop();
        // 대시보드가 열려 있고 문서를 열지 않은 상태에서는 지난 세션 파일(session.json)을 빈 상태로 덮어쓰지 않는다.
        if (IsDashboardOpen && _documents.Items.All(document => document.Path is null)) return;
        var session = CurrentSession();
        var json = session.ToJson();
        if (json == _savedSession) return;

        // 쓰지 못하면 다음에 다시 쓴다. 글은 자동 복구와 파일에 있으므로 알리지 않는다.
        try
        {
            Directory.CreateDirectory(DataFolder);
            File.WriteAllText(SessionFile, json);
            _savedSession = json;
            if (session.Documents.Count > 0) _pendingSession = null;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
        }
    }

    // 창을 띄우기 전에 부른다. 기억해 둔 창의 자리는 바로 맞추고, 문서 세션은 대시보드에서 '지난 세션 이어하기'로 열 수 있게 보관한다.
    void PrepareStartupSession()
    {
        var saved = Session.Load(SessionFile);
        _pendingSession = saved;
        if (saved?.Window is not { } bounds) return;

        var screens = new Rect(SystemParameters.VirtualScreenLeft, SystemParameters.VirtualScreenTop, SystemParameters.VirtualScreenWidth, SystemParameters.VirtualScreenHeight);
        if (screens.IntersectsWith(new Rect(bounds.Left, bounds.Top, bounds.Width, bounds.Height)))
        {
            WindowStartupLocation = WindowStartupLocation.Manual;
            (Left, Top, Width, Height) = (bounds.Left, bounds.Top, bounds.Width, bounds.Height);
            if (bounds.Maximized) WindowState = WindowState.Maximized;
        }
    }

    // 지난 세션의 문서, 커서, 사이드바, 집중 모드를 복원한다. 없어진 파일은 건너뛰고 알린다.
    void RestoreSessionDocuments(Session saved)
    {
        var (session, missing) = saved.Existing();
        _restoringSession = true;
        foreach (var document in session.Documents)
        {
            if (OpenPath(document.Path) is null) GoTo(Math.Min(document.Caret, Buffer.Text.Length), record: false);
            else missing++;
        }
        if (session.Current is { } current && FindDocument(session.Documents[current].Path) is { } shown) ShowDocument(shown);
        if (session.SidebarOpen)
        {
            OpenSidebar();
            Editor.Focus();
        }
        if (session.Zen) EnterZen(session.ZenFullscreen);
        _restoringSession = false;

        Editor.Focus();
        Editor.TextArea.Caret.BringCaretToView();
        ScheduleSessionSave();
        if (missing > 0) ShowNotice($"지난번에 열려 있던 파일 {missing}개를 찾지 못해 열지 않았습니다.");
    }
}
