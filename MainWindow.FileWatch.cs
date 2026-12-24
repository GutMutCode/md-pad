using System.IO;
using System.Windows.Threading;

namespace MdPad;

// 앱 밖에서 파일이 바뀌면 고치는 중이 아닌 문서는 바로 다시 읽고, 사이드바 목록도 맞춘다.
public partial class MainWindow
{
    static readonly TimeSpan FileWatchDebounce = TimeSpan.FromMilliseconds(120);

    readonly DispatcherTimer _fileWatchTimer = new() { Interval = FileWatchDebounce };
    readonly HashSet<string> _pendingWatchPaths = new(StringComparer.OrdinalIgnoreCase);
    readonly Dictionary<OpenDocument, string> _externalSkippedHashes = [];
    FolderWatcher? _fileWatcher;
    bool _fileWatchEnabled;

    void InitFileWatch()
    {
        _fileWatchTimer.Tick += (_, _) =>
        {
            _fileWatchTimer.Stop();
            var changed = new HashSet<string>(_pendingWatchPaths, StringComparer.OrdinalIgnoreCase);
            _pendingWatchPaths.Clear();
            CheckExternalChanges(changed);
        };
        _fileWatchEnabled = true;
        UpdateFileWatch();
    }

    void StopFileWatch()
    {
        _fileWatchEnabled = false;
        _fileWatchTimer.Stop();
        _pendingWatchPaths.Clear();
        _fileWatcher?.Dispose();
        _fileWatcher = null;
    }

    List<string> WatchedFolders()
    {
        var folders = new List<string>();
        if (!string.IsNullOrWhiteSpace(NotesFolder.Current)) folders.Add(NotesFolder.Current);
        if (_sidebar.Tree.Root.Length > 0) folders.Add(_sidebar.Tree.Root);
        foreach (var document in _documents.Items)
        {
            if (document.Path is { } path && Path.GetDirectoryName(path) is { } folder) folders.Add(folder);
        }
        return FolderWatcher.MinimalRoots(folders);
    }

    // 열린 문서나 작업 폴더가 바뀔 때 감시 대상을 맞춘다. 감시할 상위 폴더가 그대로면 다시 열지 않는다.
    void UpdateFileWatch()
    {
        if (!_fileWatchEnabled) return;
        var roots = WatchedFolders();
        if (_fileWatcher is not null && _fileWatcher.Roots.SequenceEqual(roots, StringComparer.OrdinalIgnoreCase)) return;

        _fileWatcher?.Dispose();
        _fileWatcher = roots.Count > 0 ? new FolderWatcher(roots, ScheduleExternalCheck) : null;
    }

    void ScheduleExternalCheck(string[] paths)
    {
        _ = Dispatcher.BeginInvoke(() =>
        {
            if (!_fileWatchEnabled) return;
            foreach (var path in paths) _pendingWatchPaths.Add(path);
            _fileWatchTimer.Stop();
            _fileWatchTimer.Start();
        });
    }

    // 디스크에서 바뀐 열린 문서를 다시 읽고, 사이드바와 그림도 필요하면 맞춘다.
    // paths가 null이면 창이 앞으로 왔을 때처럼 전체 안전망 확인이다.
    void CheckExternalChanges(HashSet<string>? paths = null)
    {
        if (_syncBusy) return;

        // 다른 프로그램이나 AI가 앱을 거치지 않고 만들거나 고친 글도 올린다.
        if (paths?.FirstOrDefault(path => _sync?.Contains(path) == true) is { } outside) PushLater(outside);

        RefreshReadingMarks();
        var (reloaded, _) = ReloadChanged(_ => true);
        foreach (var document in reloaded)
        {
            _externalSkippedHashes.Remove(document);
            if (document.Path is { } path && _sync?.Contains(path) == true) PushLater(path);
        }

        if (paths is null || paths.Any(MarkdownImages.IsImageFile))
        {
            foreach (var pane in _editorPanes) pane.RefreshImages();
        }

        // 사이드바는 실제 목록이 달라졌을 때만 다시 그려 스크롤이 튀지 않게 한다.
        if (IsSidebarOpen && _sidebarAccept is null && ShouldRefreshSidebar(paths))
        {
            RefreshSidebarFiles();
        }

        // 고치는 중인 문서가 밖에서 바뀌었으면, 같은 외부 내용에 대해 한 번만 알린다.
        var newlySkipped = new List<string>();
        foreach (var document in _documents.Items)
        {
            if (document.IsImage || !document.IsDirty || document.Path is not { } path || !File.Exists(path)) continue;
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

            var hash = RecoveryStore.Hash(text);
            if (_externalSkippedHashes.TryGetValue(document, out var prev) && prev == hash) continue;
            _externalSkippedHashes[document] = hash;
            newlySkipped.Add(document.Name);
        }

        if (reloaded.Count > 0 && newlySkipped.Count == 0)
        {
            var message = reloaded.Count == 1
                ? $"외부에서 바뀐 '{reloaded[0].Name}'을 다시 읽었습니다."
                : $"외부에서 바뀐 문서 {reloaded.Count}개를 다시 읽었습니다.";
            _vim?.ShowMessage(message);
        }
        else if (newlySkipped.Count > 0)
        {
            _vim?.ShowMessage($"외부에서 파일이 바뀌었지만 고치는 중인 '{string.Join(", ", newlySkipped)}'은 다시 읽지 않았습니다.");
        }
    }

    bool ShouldRefreshSidebar(HashSet<string>? paths)
    {
        if (paths is null) return true;
        var root = _sidebar.Tree.Root;
        if (root.Length == 0) return false;
        return paths.Any(path =>
        {
            try
            {
                return FileTree.IsInside(FileTree.Normalize(path), root);
            }
            catch (Exception ex) when (ex is ArgumentException or NotSupportedException or PathTooLongException)
            {
                return false;
            }
        });
    }

    // 사이드바 목록이 실제로 바뀐 경우에만 UI를 갱신해 스크롤이 튀지 않게 한다.
    void RefreshSidebarFiles()
    {
        if (!IsSidebarOpen) return;
        var before = _sidebar.Tree.Items.ToList();
        _sidebar.Tree.Refresh();
        if (!_sidebar.Tree.Items.SequenceEqual(before)) SyncSidebar();
    }
}
