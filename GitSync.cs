using System.Diagnostics;
using System.IO;
using System.Text;

namespace MdPad;

// 글 폴더를 Git 저장소로 여러 컴퓨터와 맞춘다(Obsidian Git 플러그인과 같은 방식).
// 글 폴더 자신이 저장소의 맨 위이고 origin이 있을 때만 쓴다. 코드 저장소 안의 .md는 건드리지 않는다.
// 모든 명령은 git을 실행해서 하고, 화면을 막지 않도록 부르는 쪽이 Task.Run으로 돌린다. 한 번에 하나씩만 돈다.
sealed class GitSync
{
    readonly object _gate = new();

    GitSync(string folder) => Folder = folder;

    public string Folder { get; }

    // 동기화할 수 있는 폴더면 만든다. .git이 그 폴더에 바로 있어야 하고 origin이 있어야 한다.
    public static GitSync? For(string folder)
    {
        try
        {
            if (!Directory.Exists(Path.Combine(folder, ".git"))) return null;
            var sync = new GitSync(FileTree.Normalize(folder));
            var remote = sync.Git("remote", "get-url", "origin");
            return remote.Ok && remote.Output.Trim().Length > 0 ? sync : null;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or System.ComponentModel.Win32Exception)
        {
            // git이 없거나 폴더를 읽을 수 없다.
            return null;
        }
    }

    public bool Contains(string path) => FileTree.IsInside(FileTree.Normalize(path), Folder);

    // 원격의 변경을 받는다. 받은 커밋이 있으면 true. 실패하면 이유를 던진다.
    public bool Pull()
    {
        lock (_gate) return PullLocked();
    }

    // 바뀐 글을 커밋하고, 원격을 받아 합친 뒤 올린다. 커밋한 파일 이름들을 돌려준다(없으면 빈 목록).
    public List<string> CommitAndPush()
    {
        lock (_gate)
        {
            Require(Git("add", "-A"), "바뀐 글을 모으지 못했습니다");
            var staged = Git("diff", "--cached", "--name-only", "-z");
            Require(staged, "바뀐 글을 읽지 못했습니다");
            var files = staged.Output.Split('\0', StringSplitOptions.RemoveEmptyEntries).ToList();
            if (files.Count > 0) Require(Git("commit", "-q", "-m", CommitMessage(files)), "커밋하지 못했습니다");

            PullLocked();
            if (files.Count > 0 || Ahead()) Require(Git("push", "-q", "origin", "HEAD"), "올리지 못했습니다");
            return files;
        }
    }

    public static string CommitMessage(IReadOnlyList<string> files)
    {
        var names = files.Select(Path.GetFileNameWithoutExtension).Distinct().ToList();
        var shown = string.Join(", ", names.Take(3)) + (names.Count > 3 ? $" 외 {names.Count - 3}개" : "");
        return $"MdPad 자동 저장: {shown} ({Environment.MachineName})";
    }

    bool PullLocked()
    {
        var before = Git("rev-parse", "HEAD").Output.Trim();
        var pull = Git("pull", "-q", "--rebase", "--autostash");
        if (!pull.Ok)
        {
            // 같은 줄을 두 곳에서 고쳐 합치지 못했다. 반쯤 합친 상태로 두지 않고 되돌린 뒤 알린다.
            if (Directory.Exists(Path.Combine(Folder, ".git", "rebase-merge")) || Directory.Exists(Path.Combine(Folder, ".git", "rebase-apply")))
            {
                Git("rebase", "--abort");
                throw new GitSyncException("다른 컴퓨터에서 같은 곳을 고쳐 자동으로 합치지 못했습니다. 글 폴더에서 git pull로 직접 합쳐 주세요.", conflict: true);
            }
            throw new GitSyncException("받아 오지 못했습니다: " + FirstLine(pull.Output));
        }
        return Git("rev-parse", "HEAD").Output.Trim() != before;
    }

    bool Ahead()
    {
        var count = Git("rev-list", "--count", "@{upstream}..HEAD");
        return !count.Ok || count.Output.Trim() != "0";
    }

    static void Require((bool Ok, string Output) result, string failure)
    {
        if (!result.Ok) throw new GitSyncException($"{failure}: {FirstLine(result.Output)}");
    }

    static string FirstLine(string text) => text.Trim().Split('\n').FirstOrDefault()?.Trim() ?? "";

    (bool Ok, string Output) Git(params string[] args)
    {
        var start = new ProcessStartInfo("git")
        {
            WorkingDirectory = Folder,
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            StandardOutputEncoding = Encoding.UTF8,
            StandardErrorEncoding = Encoding.UTF8,
        };
        // 비밀번호를 물으면 창 없이 멈추므로 묻지 않고 실패하게 한다. 로그인은 Git Credential Manager가 맡는다.
        start.Environment["GIT_TERMINAL_PROMPT"] = "0";
        // 한글 파일 이름을 \354\225... 대신 그대로 받는다.
        start.ArgumentList.Add("-c");
        start.ArgumentList.Add("core.quotepath=false");
        foreach (var arg in args) start.ArgumentList.Add(arg);

        using var process = Process.Start(start)!;
        var output = process.StandardOutput.ReadToEndAsync();
        var error = process.StandardError.ReadToEndAsync();
        if (!process.WaitForExit(60_000))
        {
            process.Kill(entireProcessTree: true);
            return (false, "git이 60초 안에 끝나지 않았습니다.");
        }
        return (process.ExitCode == 0, output.Result + error.Result);
    }
}

sealed class GitSyncException(string message, bool conflict = false) : Exception(message)
{
    public bool IsConflict { get; } = conflict;
}
