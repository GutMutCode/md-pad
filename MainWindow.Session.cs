using System.IO;
using System.Windows;

namespace MdPad;

// 끝낼 때의 문서, 커서, 사이드바, 집중 모드, 창의 자리를 저장했다가 다음에 켤 때 다시 연다.
// 미리보기 설정과 따로 띄운 미리보기 창은 각자 따로 기억한다.
public partial class MainWindow
{
    static readonly string SessionFile = Path.Combine(DataFolder, "session.json");

    readonly System.Windows.Threading.DispatcherTimer _sessionTimer = new() { Interval = TimeSpan.FromSeconds(1) };
    string? _savedSession;
    bool _restoringSession;

    // 창이 뜬 뒤에 열 사이드바와 집중 모드, 열지 못한 파일 수.
    Session? _sessionToRestore;
    int _missingSessionFiles;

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
        var json = CurrentSession().ToJson();
        if (json == _savedSession) return;

        // 쓰지 못하면 다음에 다시 쓴다. 글은 자동 복구와 파일에 있으므로 알리지 않는다.
        try
        {
            Directory.CreateDirectory(DataFolder);
            File.WriteAllText(SessionFile, json);
            _savedSession = json;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
        }
    }

    // 창을 띄우기 전에 부른다. 창의 자리와 문서를 연다. 그 모니터를 뗐으면 기억한 자리를 버린다.
    void RestoreSession()
    {
        if (Session.Load(SessionFile) is not { } saved) return;

        if (saved.Window is { } bounds)
        {
            var screens = new Rect(SystemParameters.VirtualScreenLeft, SystemParameters.VirtualScreenTop, SystemParameters.VirtualScreenWidth, SystemParameters.VirtualScreenHeight);
            if (screens.IntersectsWith(new Rect(bounds.Left, bounds.Top, bounds.Width, bounds.Height)))
            {
                WindowStartupLocation = WindowStartupLocation.Manual;
                (Left, Top, Width, Height) = (bounds.Left, bounds.Top, bounds.Width, bounds.Height);
                if (bounds.Maximized) WindowState = WindowState.Maximized;
            }
        }

        var (session, missing) = saved.Existing();
        _restoringSession = true;
        foreach (var document in session.Documents)
        {
            if (OpenPath(document.Path) is null) GoTo(Math.Min(document.Caret, Buffer.Text.Length), record: false);
            else missing++;
        }
        if (session.Current is { } current && FindDocument(session.Documents[current].Path) is { } shown) ShowDocument(shown);
        _restoringSession = false;

        _sessionToRestore = session;
        _missingSessionFiles = missing;
    }

    // 창이 뜬 뒤에(Loaded) 부른다. 없어진 파일은 건너뛰었다고 알린다.
    void RestoreSessionLayout()
    {
        if (_sessionToRestore is not { } session) return;

        _restoringSession = true;
        if (session.SidebarOpen)
        {
            OpenSidebar();
            Editor.Focus();
        }
        if (session.Zen) EnterZen(session.ZenFullscreen);
        _restoringSession = false;
        Editor.TextArea.Caret.BringCaretToView();
        if (_missingSessionFiles > 0) ShowNotice($"지난번에 열려 있던 파일 {_missingSessionFiles}개를 찾지 못해 열지 않았습니다.");
    }
}
