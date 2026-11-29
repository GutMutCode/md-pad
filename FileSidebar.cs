using System.IO;
using System.Windows.Input;

namespace MdPad;

// 사이드바가 앱에 부탁하는 일. 로직 테스트는 가짜로 바꿔 끼운다.
interface IFileSidebarHost
{
    // 문서를 연다. 열지 못한 이유가 있으면 돌려준다. 저장 여부를 물어 사용자가 취소했을 때는 null이다.
    string? OpenDocument(string path);
    void CloseSidebar();
    void FocusEditor();

    // 입력 줄을 열어 글을 받는다. 취소하면 accept를 부르지 않는다.
    void AskForText(string label, string initial, int selectionLength, Action<string> accept);

    // path(또는 그 안)의 문서를 편집 중이면 저장 여부를 묻는다. 지우면 안 되면 false.
    bool BeforeDeleting(string path);
    void AfterDeleted(string path);
    void DocumentMoved(string from, string to);
    bool SendToTrash(string path);

    // 사이드바가 path의 파일을 만들거나 옮기거나 지웠다. 저장처럼 Git 동기화가 올리게 한다.
    void FilesChanged(string path);
    void CopyText(string text);
    void ShowKeys();
}

// 파일 사이드바의 키. treemacs-evil과 Doom Emacs의 neotree를 따른다. 파일을 덮어쓰거나 바로 지우는 명령은 없다.
sealed class FileSidebar(IFileSidebarHost host)
{
    public const char EscapeKey = VimMode.EscapeKey;
    public const char EnterKey = '\r';
    public const char TabKey = '\t';
    public const char CtrlW = VimMode.CtrlW;
    public const char CtrlL = VimMode.CtrlL;
    const char HomeKey = '\x1c';

    readonly IFileSidebarHost _host = host;
    char _pending;
    int _count;
    Action? _confirm;

    public event Action? Changed;

    public FileTree Tree { get; } = new();

    public string Message { get; private set; } = "";

    // 한글 입력 상태에서도 같은 명령이 되도록 눌린 키로 판단한다. 처리했으면 true.
    public bool OnKeyDown(Key key, ModifierKeys modifiers)
    {
        if (modifiers == (ModifierKeys.Alt | ModifierKeys.Shift))
        {
            if (key == Key.H) RootUp();
            else if (key == Key.L) RootDown();
            else return false;

            Changed?.Invoke();
            return true;
        }
        if (modifiers.HasFlag(ModifierKeys.Alt)) return false;
        if (modifiers.HasFlag(ModifierKeys.Control))
        {
            if (key == Key.W) Process(CtrlW);
            else if (_pending == CtrlW && key is Key.H or Key.L) Process(key == Key.H ? 'h' : 'l');
            else if (key == Key.L && modifiers == ModifierKeys.Control) Process(CtrlL);
            else return false;
            return true;
        }

        var c = key switch
        {
            Key.Escape => EscapeKey,
            Key.Return => EnterKey,
            Key.Tab => TabKey,
            Key.Down => 'j',
            Key.Up => 'k',
            Key.Left => 'h',
            Key.Right => 'l',
            Key.Home => HomeKey,
            Key.End => 'G',
            Key.Delete => 'd',
            Key.F2 => 'R',
            _ => VimMode.ToChar(key, modifiers.HasFlag(ModifierKeys.Shift)),
        };
        if (c == '\0') return false;

        Process(c);
        return true;
    }

    // 마우스. 폴더를 두 번 누르면 펴고 접고, 파일을 두 번 누르면 연다.
    public void DoubleClick(int index)
    {
        Tree.Select(index);
        Process(Tree.SelectedItem is { IsDirectory: true } ? TabKey : EnterKey);
    }

    // 폴더 이름 앞의 ▸ ▾를 누르면 펴고 접는다.
    public void ClickArrow(int index)
    {
        Tree.Select(index);
        Process(TabKey);
    }

    public void Process(char c)
    {
        Message = "";
        if (_confirm is { } confirm)
        {
            _confirm = null;
            if (c is 'y' or 'Y') confirm();
            else Message = "취소했습니다.";
        }
        else if (_pending != '\0')
        {
            var pending = _pending;
            _pending = '\0';
            if (c != EscapeKey) HandlePending(pending, c);
        }
        else if (char.IsAsciiDigit(c) && (c != '0' || _count > 0))
        {
            _count = _count * 10 + (c - '0');
            Changed?.Invoke();
            return;
        }
        else
        {
            HandleKey(c);
        }

        _count = 0;
        Changed?.Invoke();
    }

    void HandleKey(char c)
    {
        var item = Tree.SelectedItem;
        switch (c)
        {
            case 'j': Tree.Select(Tree.Selected + Math.Max(_count, 1)); break;
            case 'k': Tree.Select(Tree.Selected - Math.Max(_count, 1)); break;
            case 'G': Tree.Select(Tree.Items.Count - 1); break;
            case HomeKey: Tree.Select(0); break;
            case 'l' or EnterKey: OpenOrExpand(item); break;
            case 'h': CollapseOrUp(item); break;
            case TabKey:
                if (item is { IsDirectory: true, Depth: > 0 }) Tree.SetExpanded(item.FullPath, !item.IsExpanded);
                break;
            case 'H': CollapseParent(); break;
            case 'u': Tree.SelectParent(); break;
            case 'g' or 'c' or 'y' or 't' or CtrlW or ' ': _pending = c; break;
            case 'd': Delete(item); break;
            case 'R': Rename(item); break;
            case 'm': AskForTarget(item, "옮길 곳", Move); break;
            case 'q': _host.CloseSidebar(); break;
            case '?': _host.ShowKeys(); break;
            case EscapeKey or CtrlL: _host.FocusEditor(); break;
        }
    }

    void HandlePending(char pending, char c)
    {
        var item = Tree.SelectedItem;
        switch (pending)
        {
            case 'g':
                if (c == 'g') Tree.Select(0);
                else if (c == 'r') Tree.Refresh();
                break;
            case 'c':
                if (c == 'f') Create(item, isFolder: false);
                else if (c == 'd') Create(item, isFolder: true);
                break;
            case 'y':
                if (item is null) break;
                if (c == 'f') AskForTarget(item, "복사할 곳", Copy);
                else if (c == 'a') CopyText(item.FullPath);
                else if (c == 'n') CopyText(item.Name);
                else if (c == 'r') CopyText(Path.GetRelativePath(Tree.Root, item.FullPath));
                break;
            case 't':
                if (c == 'h')
                {
                    Tree.ToggleHidden();
                    Message = Tree.ShowHidden ? "숨김 파일을 보여 줍니다." : "숨김 파일을 숨깁니다.";
                }
                break;
            case CtrlW:
                if (c == 'l') _host.FocusEditor();
                break;
            case ' ':
                if (c == 'e') _host.CloseSidebar();
                else if (c == '?') _host.ShowKeys();
                else if (c == 'o') _pending = 'o';
                break;
            case 'o':
                if (c == 'p') _host.CloseSidebar();
                break;
        }
    }

    void OpenOrExpand(FileTreeItem? item)
    {
        if (item is null) return;

        if (item.IsDirectory)
        {
            if (item.Depth > 0) Tree.SetExpanded(item.FullPath, true);
            return;
        }
        Attempt("열 수 없습니다", () => Message = _host.OpenDocument(item.FullPath) ?? "");
    }

    void CollapseOrUp(FileTreeItem? item)
    {
        if (item is { IsDirectory: true, IsExpanded: true, Depth: > 0 }) Tree.SetExpanded(item.FullPath, false);
        else Tree.SelectParent();
    }

    void CollapseParent()
    {
        var parent = Tree.ParentIndex(Tree.Selected);
        if (parent <= 0) return;

        var folder = Tree.Items[parent].FullPath;
        Tree.Select(parent);
        Tree.SetExpanded(folder, false);
    }

    void RootUp()
    {
        Message = "";
        if (Path.GetDirectoryName(Tree.Root) is not { } parent)
        {
            Message = "더 위 폴더가 없습니다.";
            return;
        }

        var previous = Tree.Root;
        Tree.SetRoot(parent);
        Tree.SetExpanded(previous, true);
        Tree.Reveal(previous);
    }

    void RootDown()
    {
        Message = "";
        if (Tree.SelectedItem is { IsDirectory: true, Depth: > 0 } item) Tree.SetRoot(item.FullPath);
        else Message = "폴더에서 쓸 수 있습니다.";
    }

    void Create(FileTreeItem? item, bool isFolder)
    {
        if (item is null) return;

        var parent = item.IsDirectory ? item.FullPath : Path.GetDirectoryName(item.FullPath)!;
        var where = Path.GetRelativePath(Tree.Root, parent);
        var label = $"{(isFolder ? "새 폴더" : "새 파일")} ({(where == "." ? Path.GetFileName(Tree.Root) : where)}\\)";
        _host.AskForText(label, "", 0, input =>
        {
            Message = "";
            Attempt("만들 수 없습니다", () =>
            {
                var target = ResolveTarget(parent, input);
                if (target is null) return;
                if (!isFolder && Path.GetExtension(target).Length == 0) target += ".md";
                if (Exists(target))
                {
                    Message = $"이미 있습니다: {Path.GetFileName(target)}";
                    return;
                }

                if (isFolder)
                {
                    Directory.CreateDirectory(target);
                }
                else
                {
                    Directory.CreateDirectory(Path.GetDirectoryName(target)!);
                    using (new FileStream(target, FileMode.CreateNew)) { }

                    // 빈 폴더는 Git이 담지 않으므로 파일만 알린다.
                    _host.FilesChanged(target);
                }
                Tree.Reveal(target);
            });
            Changed?.Invoke();
        });
    }

    void Rename(FileTreeItem? item)
    {
        if (item is not { Depth: > 0 })
        {
            Message = "맨 위 폴더는 이름을 바꿀 수 없습니다.";
            return;
        }

        var stem = item.IsDirectory ? item.Name.Length : Path.GetFileNameWithoutExtension(item.Name).Length;
        _host.AskForText("새 이름", item.Name, stem, input =>
        {
            Message = "";
            Attempt("이름을 바꿀 수 없습니다", () =>
            {
                var name = input.Trim();
                if (name.Length == 0 || name == item.Name) return;
                if (name.IndexOfAny(Path.GetInvalidFileNameChars()) >= 0)
                {
                    Message = $"이름에 쓸 수 없는 글자가 있습니다: {name}";
                    return;
                }

                var target = Path.Combine(Path.GetDirectoryName(item.FullPath)!, name);

                // 대소문자만 바꾸는 경우는 같은 파일이므로 막지 않는다.
                if (Exists(target) && !FileTree.SamePath(target, item.FullPath))
                {
                    Message = $"이미 있습니다: {name}";
                    return;
                }
                MoveEntry(item, target);
            });
            Changed?.Invoke();
        });
    }

    // 옮기기와 복사: 입력한 곳이 있는 폴더면 그 안으로, 없으면 새 경로로 본다. treemacs와 같다.
    void AskForTarget(FileTreeItem? item, string label, Action<FileTreeItem, string> apply)
    {
        if (item is not { Depth: > 0 })
        {
            Message = "맨 위 폴더는 옮기거나 복사할 수 없습니다.";
            return;
        }

        var initial = Path.GetRelativePath(Tree.Root, item.FullPath);
        _host.AskForText(label, initial, initial.Length, input =>
        {
            Message = "";
            Attempt($"{label}에 쓸 수 없습니다", () =>
            {
                if (ResolveTarget(Tree.Root, input) is not { } target) return;
                if (Directory.Exists(target)) target = Path.Combine(target, item.Name);
                if (FileTree.SamePath(target, item.FullPath)) return;
                if (Exists(target))
                {
                    Message = $"이미 있습니다: {target}";
                    return;
                }
                if (FileTree.IsInside(target, item.FullPath))
                {
                    Message = "폴더를 자기 안으로 넣을 수 없습니다.";
                    return;
                }
                apply(item, target);
            });
            Changed?.Invoke();
        });
    }

    void Move(FileTreeItem item, string target) => MoveEntry(item, target);

    void MoveEntry(FileTreeItem item, string target)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(target)!);
        if (item.IsDirectory) Directory.Move(item.FullPath, target);
        else File.Move(item.FullPath, target);

        Tree.Moved(item.FullPath, target);
        _host.DocumentMoved(item.FullPath, target);

        // 글 폴더 밖으로 나가거나 안으로 들어올 수도 있으니 두 곳 다 알린다.
        _host.FilesChanged(item.FullPath);
        _host.FilesChanged(target);
        Tree.Reveal(target);
    }

    void Copy(FileTreeItem item, string target)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(target)!);
        if (item.IsDirectory) CopyFolder(item.FullPath, target);
        else File.Copy(item.FullPath, target, overwrite: false);
        _host.FilesChanged(target);
        Tree.Reveal(target);
    }

    static void CopyFolder(string from, string to)
    {
        Directory.CreateDirectory(to);
        foreach (var file in Directory.GetFiles(from)) File.Copy(file, Path.Combine(to, Path.GetFileName(file)), overwrite: false);
        foreach (var folder in Directory.GetDirectories(from)) CopyFolder(folder, Path.Combine(to, Path.GetFileName(folder)));
    }

    void Delete(FileTreeItem? item)
    {
        if (item is not { Depth: > 0 })
        {
            Message = "맨 위 폴더는 지울 수 없습니다.";
            return;
        }

        Message = item.IsDirectory
            ? $"{item.Name} 폴더를 안의 내용까지 휴지통으로 보낼까요? (y/n)"
            : $"{item.Name} 휴지통으로 보낼까요? (y/n)";
        _confirm = () => Attempt("휴지통으로 보낼 수 없습니다", () =>
        {
            if (!_host.BeforeDeleting(item.FullPath))
            {
                Message = "취소했습니다.";
                return;
            }
            if (!_host.SendToTrash(item.FullPath))
            {
                Message = "휴지통으로 보내지 못했습니다. 파일은 그대로입니다.";
                return;
            }

            _host.AfterDeleted(item.FullPath);
            _host.FilesChanged(item.FullPath);
            Tree.Refresh();
            Message = "휴지통으로 보냈습니다.";
        });
    }

    void CopyText(string text)
    {
        _host.CopyText(text);
        Message = $"복사했습니다: {text}";
    }

    // 입력한 경로를 기준 폴더에서 풀어 전체 경로로 만든다. 쓸 수 없는 글자가 있으면 알리고 null을 돌려준다.
    string? ResolveTarget(string baseFolder, string input)
    {
        var text = input.Trim().Replace('/', Path.DirectorySeparatorChar);
        if (text.Length == 0) return null;

        var full = FileTree.Normalize(Path.Combine(baseFolder, text));
        var root = Path.GetPathRoot(full) ?? "";
        var names = full[root.Length..].Split(Path.DirectorySeparatorChar, StringSplitOptions.RemoveEmptyEntries);
        if (names.Any(name => name.IndexOfAny(Path.GetInvalidFileNameChars()) >= 0))
        {
            Message = $"경로에 쓸 수 없는 글자가 있습니다: {input}";
            return null;
        }
        return full;
    }

    static bool Exists(string path) => File.Exists(path) || Directory.Exists(path);

    void Attempt(string failure, Action action)
    {
        try
        {
            action();
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or ArgumentException or NotSupportedException)
        {
            Message = $"{failure}: {ex.Message}";
            Tree.Refresh();
        }
    }
}
