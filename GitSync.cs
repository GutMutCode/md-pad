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

    (bool Ok, string Output) Git(params string[] args) => Run(Folder, args);

    internal static (bool Ok, string Output) Run(string folder, params string[] args)
    {
        var start = new ProcessStartInfo("git")
        {
            WorkingDirectory = folder,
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

sealed class GitSyncException(string message, bool conflict = false, bool needsIdentity = false) : Exception(message)
{
    public bool IsConflict { get; } = conflict;

    // 커밋에 쓸 이름과 이메일이 없어 멈췄다.
    public bool NeedsIdentity { get; } = needsIdentity;
}

// 글 폴더를 Git 원격 저장소와 잇는다(파일 메뉴의 "Git 동기화 설정..."). 터미널 없이 앱에서 처음 한 번 준비한다.
// - 글 폴더가 비어 있으면 원격 저장소를 받아 온다(clone).
// - 글이 있고 Git 저장소가 아니면 저장소로 만들고 첫 커밋을 올린다. 원격에 이미 글이 있으면 섞지 않고 멈춘다.
// - 이미 Git 저장소면 origin을 그 주소로 잇고, 원격이 비어 있으면 올린다.
// macOS 앱의 GitSetup과 같다.
static class GitSetup
{
    public enum Outcome { Cloned, Created, Connected }

    static string Home => Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);

    static (bool Ok, string Output) Run(string folder, params string[] args)
    {
        try
        {
            return GitSync.Run(folder, args);
        }
        catch (Exception ex) when (ex is System.ComponentModel.Win32Exception or IOException or InvalidOperationException)
        {
            return (false, "git을 실행하지 못했습니다: " + ex.Message);
        }
    }

    // git이 쓸 작성자. 글 폴더(저장소면 그 설정, 아니면 전체 설정)에서 읽는다. 없으면 빈 글자다.
    public static (string Name, string Email) Identity(string folder)
    {
        var at = Directory.Exists(Path.Combine(folder, ".git")) ? folder : Home;
        string Read(string key)
        {
            var result = Run(at, "config", key);
            return result.Ok ? result.Output.Trim() : "";
        }
        return (Read("user.name"), Read("user.email"));
    }

    // 글 폴더가 이어진 원격 저장소의 주소. 없으면 null.
    public static string? Remote(string folder)
    {
        if (!Directory.Exists(folder)) return null;
        var origin = Run(folder, "remote", "get-url", "origin");
        return origin.Ok && origin.Output.Trim().Length > 0 ? origin.Output.Trim() : null;
    }

    // 준비한다. name과 email이 있으면 이 저장소의 작성자로 정한다. 없는데 git에도 작성자가 없으면 멈춘다.
    public static Outcome Prepare(string folder, string remote, string name = "", string email = "")
    {
        remote = remote.Trim();
        name = name.Trim();
        email = email.Trim();
        if (remote.Length == 0) throw new GitSyncException("원격 저장소 주소를 입력하세요.");
        if (!Run(Home, "--version").Ok) throw new GitSyncException("git이 설치되어 있지 않습니다. Git for Windows를 설치한 뒤 다시 해 주세요(https://git-scm.com).");
        var current = Identity(folder);
        if ((name.Length == 0 && current.Name.Length == 0) || (email.Length == 0 && current.Email.Length == 0))
            throw new GitSyncException("커밋에 쓸 이름과 이메일을 입력하세요.", needsIdentity: true);

        // 원격에 닿는지와 원격이 비어 있는지 먼저 본다. 로그인이 안 되면 여기서 알린다.
        var heads = Run(Home, "ls-remote", "--heads", remote);
        if (!heads.Ok) throw new GitSyncException(Explain(heads.Output, remote));
        var remoteEmpty = heads.Output.Trim().Length == 0;

        Directory.CreateDirectory(folder);
        void SetIdentity()
        {
            if (name.Length > 0) Require(Run(folder, "config", "user.name", name), "이름을 정하지 못했습니다");
            if (email.Length > 0) Require(Run(folder, "config", "user.email", email), "이메일을 정하지 못했습니다");
        }

        if (Directory.Exists(Path.Combine(folder, ".git")))
        {
            var origin = Run(folder, "remote", "get-url", "origin");
            Require(origin.Ok ? Run(folder, "remote", "set-url", "origin", remote) : Run(folder, "remote", "add", "origin", remote), "원격 저장소를 잇지 못했습니다");
            SetIdentity();
            CommitAll(folder);
            if (remoteEmpty)
            {
                Require(Run(folder, "push", "-u", "origin", "HEAD"), "올리지 못했습니다");
            }
            else
            {
                Require(Run(folder, "fetch", "-q", "origin"), "받아 오지 못했습니다");
                var branch = Run(folder, "rev-parse", "--abbrev-ref", "HEAD").Output.Trim();
                Require(Run(folder, "branch", "--set-upstream-to", "origin/" + branch), $"원격의 {branch} 브랜치와 잇지 못했습니다");
                var pull = Run(folder, "pull", "-q", "--rebase", "--autostash");
                if (!pull.Ok)
                {
                    Run(folder, "rebase", "--abort");
                    throw new GitSyncException("원격 저장소의 글과 합치지 못했습니다. 글 폴더에서 git pull로 직접 합쳐 주세요: " + FirstLine(pull.Output));
                }
                Require(Run(folder, "push", "-q", "origin", "HEAD"), "올리지 못했습니다");
            }
            return Outcome.Connected;
        }

        // 탐색기가 만드는 desktop.ini, Thumbs.db만 있으면 빈 폴더로 본다.
        string[] ignorable = ["desktop.ini", "Thumbs.db", ".DS_Store"];
        var entries = Directory.EnumerateFileSystemEntries(folder).Where(entry => !ignorable.Contains(Path.GetFileName(entry), StringComparer.OrdinalIgnoreCase)).ToList();
        if (entries.Count == 0)
        {
            foreach (var entry in Directory.EnumerateFiles(folder)) File.Delete(entry);
            Require(Run(Path.GetDirectoryName(folder)!, "clone", "-q", remote, folder), "받아 오지 못했습니다");
            SetIdentity();
            return Outcome.Cloned;
        }

        // 글이 있는 폴더에 원격의 다른 글을 섞으면 같은 이름의 파일이 부딪치므로 하지 않는다.
        if (!remoteEmpty) throw new GitSyncException("원격 저장소에 이미 글이 있습니다. 비어 있는 폴더를 글 폴더로 고르면 그 글을 받아 옵니다.");
        Require(Run(folder, "init", "-q", "-b", "main"), "Git 저장소로 만들지 못했습니다");
        Require(Run(folder, "remote", "add", "origin", remote), "원격 저장소를 잇지 못했습니다");
        SetIdentity();
        CommitAll(folder);
        Require(Run(folder, "push", "-q", "-u", "origin", "main"), "올리지 못했습니다");
        return Outcome.Created;
    }

    // 바뀐 글이 있으면 첫 커밋으로 남긴다.
    static void CommitAll(string folder)
    {
        Require(Run(folder, "add", "-A"), "글을 모으지 못했습니다");
        var staged = Run(folder, "diff", "--cached", "--name-only");
        if (staged.Ok && staged.Output.Trim().Length > 0) Require(Run(folder, "commit", "-q", "-m", "MdPad 글 첫 커밋"), "커밋하지 못했습니다");
    }

    // git의 실패를 무엇을 하면 되는지로 바꿔 알린다.
    public static string Explain(string output, string remote)
    {
        var text = output.ToLowerInvariant();
        if (text.Contains("authentication failed") || text.Contains("could not read username") || text.Contains("terminal prompts disabled")
            || text.Contains("permission denied") || text.Contains("invalid username or password") || text.Contains("403"))
        {
            return $"원격 저장소에 로그인하지 못했습니다. 터미널에서 git ls-remote {remote}를 한 번 실행해 로그인해 두세요"
                + "(GitHub는 Git Credential Manager 창이나 gh auth login, SSH 주소면 SSH 키를 등록). 그 뒤 다시 설정하면 됩니다.";
        }
        if (text.Contains("not found") || text.Contains("does not appear to be a git repository") || text.Contains("does not exist"))
            return "원격 저장소를 찾을 수 없습니다. 주소를 확인하세요. 비공개 저장소면 로그인도 되어 있어야 합니다.";
        if (text.Contains("could not resolve host") || text.Contains("unable to access"))
            return "원격 저장소에 닿지 못했습니다. 인터넷 연결과 주소를 확인하세요: " + FirstLine(output);
        return "원격 저장소를 읽지 못했습니다: " + FirstLine(output);
    }

    static void Require((bool Ok, string Output) result, string failure)
    {
        if (!result.Ok) throw new GitSyncException($"{failure}: {FirstLine(result.Output)}");
    }

    static string FirstLine(string text) => text.Trim().Split('\n').FirstOrDefault()?.Trim() ?? "";
}
