using System.IO;

namespace MdPad;

// FileSystemWatcher로 폴더 안의 외부 파일 변경을 감시한다. atomic 저장(임시 파일→이름 바꾸기)과 새 파일 생성까지 모두 잡는다.
sealed class FolderWatcher : IDisposable
{
    readonly List<FileSystemWatcher> _watchers = [];
    readonly Action<string[]> _onEvents;
    bool _disposed;

    public IReadOnlyList<string> Roots { get; }

    public FolderWatcher(IEnumerable<string> roots, Action<string[]> onEvents)
    {
        _onEvents = onEvents;
        Roots = MinimalRoots(roots);

        foreach (var root in Roots)
        {
            try
            {
                var watcher = new FileSystemWatcher(root)
                {
                    IncludeSubdirectories = true,
                    NotifyFilter = NotifyFilters.FileName
                        | NotifyFilters.DirectoryName
                        | NotifyFilters.LastWrite
                        | NotifyFilters.Size
                        | NotifyFilters.CreationTime,
                    InternalBufferSize = 32768,
                };
                watcher.Changed += (_, e) => Emit(e.FullPath);
                watcher.Created += (_, e) => Emit(e.FullPath);
                watcher.Deleted += (_, e) => Emit(e.FullPath);
                watcher.Renamed += (_, e) => Emit(e.OldFullPath, e.FullPath);
                watcher.Error += (_, _) => Emit(root);
                watcher.EnableRaisingEvents = true;
                _watchers.Add(watcher);
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or ArgumentException)
            {
                // 접근할 수 없거나 사라진 폴더는 건너뛴다.
            }
        }
    }

    void Emit(params string?[] rawPaths)
    {
        if (_disposed) return;

        var relevant = new List<string>(rawPaths.Length);
        foreach (var path in rawPaths)
        {
            if (string.IsNullOrEmpty(path) || IsGitInternal(path)) continue;
            relevant.Add(path);
        }
        if (relevant.Count > 0) _onEvents(relevant.ToArray());
    }

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        foreach (var watcher in _watchers)
        {
            try
            {
                watcher.EnableRaisingEvents = false;
                watcher.Dispose();
            }
            catch (Exception)
            {
            }
        }
        _watchers.Clear();
    }

    // 중복되거나 이미 감시하는 상위 폴더 아래에 들어간 폴더를 줄인다.
    public static List<string> MinimalRoots(IEnumerable<string> paths)
    {
        var unique = new List<string>();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var raw in paths)
        {
            if (string.IsNullOrWhiteSpace(raw)) continue;
            string normalized;
            try
            {
                normalized = FileTree.Normalize(raw);
            }
            catch (Exception ex) when (ex is ArgumentException or NotSupportedException or PathTooLongException)
            {
                continue;
            }
            if (!Directory.Exists(normalized)) continue;
            if (seen.Add(normalized)) unique.Add(normalized);
        }

        unique.Sort((a, b) =>
        {
            var len = a.Length.CompareTo(b.Length);
            return len != 0 ? len : StringComparer.OrdinalIgnoreCase.Compare(a, b);
        });

        var result = new List<string>();
        foreach (var path in unique)
        {
            var covered = result.Any(root => FileTree.IsInside(path, root));
            if (!covered) result.Add(path);
        }
        result.Sort(StringComparer.OrdinalIgnoreCase);
        return result;
    }

    // .git 내부 파일(인덱스·오브젝트 등) 변동은 작업 파일 변경이 아니므로 무시한다.
    public static bool IsGitInternal(string path)
    {
        if (string.IsNullOrEmpty(path)) return false;
        foreach (var part in path.Split(['\\', '/'], StringSplitOptions.RemoveEmptyEntries))
        {
            if (part.Equals(".git", StringComparison.OrdinalIgnoreCase)) return true;
        }
        return false;
    }
}
