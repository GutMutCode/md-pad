using System.IO;
using MdPad;

namespace MdPad.Mcp;

// 앱이 꺼져 있을 때 도구로 고친 글을 Git에 올린다. 앱이 켜져 있으면 앱이 올리므로 나서지 않는다.
// 앱의 "Git 동기화" 설정을 따르고, 고치기가 잠시 멈추면 한 번에 올린다. MCP 서버가 끝날 때 남은 것도 올린다.
// 올리지 못한 글은 남아 있다가 다음에 고칠 때나 앱을 켤 때 올라간다.
sealed class BackgroundSync(string dataFolder, TimeSpan delay)
{
    readonly object _gate = new();
    Timer? _timer;
    string? _pending;

    // 마지막으로 올리지 못한 까닭. 올렸으면 null.
    public string? LastError { get; private set; }

    public bool IsPending
    {
        get { lock (_gate) return _pending is not null; }
    }

    // 앱의 LoadOnOff처럼 설정 파일이 없으면 켜진 것이다.
    bool IsOn
    {
        get
        {
            try
            {
                return File.ReadAllText(Path.Combine(dataFolder, "git-sync.txt")).Trim() != "off";
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
                return true;
            }
        }
    }

    public void Later(string notesRoot)
    {
        if (!IsOn || !Directory.Exists(Path.Combine(notesRoot, ".git"))) return;
        lock (_gate)
        {
            _pending = notesRoot;
            _timer ??= new Timer(_ => Flush());
            _timer.Change(delay, Timeout.InfiniteTimeSpan);
        }
    }

    public void Flush()
    {
        string root;
        lock (_gate)
        {
            if (_pending is null) return;
            root = _pending;
            _pending = null;
            _timer?.Change(Timeout.InfiniteTimeSpan, Timeout.InfiniteTimeSpan);
        }

        // 그 사이 앱을 켰으면 앱이 켜면서 올린다.
        if (!IsOn || AppBridge.Send(new BridgeRequest("ping")) is not null) return;
        try
        {
            GitSync.For(root)?.CommitAndPush();
            LastError = null;
        }
        catch (Exception ex)
        {
            LastError = ex.Message;
        }
    }
}
