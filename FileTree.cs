using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Windows;
using System.Windows.Controls;

namespace MdPad;

// 사이드바의 한 줄.
sealed record FileTreeItem(string FullPath, string Name, int Depth, bool IsDirectory, bool IsExpanded, bool IsCurrent)
{
    public string Arrow => IsDirectory ? (IsExpanded ? "▾" : "▸") : "";

    public FileIcon Icon => FileIcons.For(Name, IsDirectory, IsExpanded);

    // UI Automation이 이 글을 항목 이름으로 쓴다.
    public override string ToString() => Name;
}

// 사이드바 한 줄의 들여쓰기. 깊이 들어가도 커서 줄의 이름은 다 보이도록, 넘치면 들여쓰기부터 줄이고 줄인 자리에 …를 둔다.
// 이름만으로도 넘치면 … 자리만 남기고 이름 끝을 자른다. 다른 줄은 트리 모양을 지킨다.
static class SidebarRow
{
    public static (double Indent, bool Elided) Indent(int depth, double step, double textWidth, double room, bool selected, double ellipsis)
    {
        var full = depth * step;
        if (!selected || full + textWidth <= room) return (full, false);
        var indent = Math.Max(ellipsis, room - textWidth);
        return indent < full ? (indent, true) : (full, false);
    }
}

// 글자색을 테마 색의 이름(heading1, muted 등)으로 정한다. 창의 "Theme.이름" 리소스를 따라가므로 테마를 바꾸면 함께 바뀐다.
static class ThemeColor
{
    public static readonly DependencyProperty ForegroundProperty = DependencyProperty.RegisterAttached(
        "Foreground", typeof(string), typeof(ThemeColor), new PropertyMetadata(null, (target, e) =>
        {
            if (target is TextBlock text && e.NewValue is string name) text.SetResourceReference(TextBlock.ForegroundProperty, "Theme." + name);
        }));

    public static string? GetForeground(DependencyObject target) => (string?)target.GetValue(ForegroundProperty);

    public static void SetForeground(DependencyObject target, string? value) => target.SetValue(ForegroundProperty, value);
}

// 사이드바 한 줄을 놓는다. 자식은 … 표시, 화살표, 이름 차례다. 폭이 바뀌거나 커서가 오가면 들여쓰기를 다시 정한다.
sealed class SidebarRowPanel : Panel
{
    public const double Step = 14;

    public static readonly DependencyProperty DepthProperty = DependencyProperty.Register(
        nameof(Depth), typeof(int), typeof(SidebarRowPanel), new FrameworkPropertyMetadata(0, FrameworkPropertyMetadataOptions.AffectsMeasure));

    public static readonly DependencyProperty SelectedProperty = DependencyProperty.Register(
        nameof(Selected), typeof(bool), typeof(SidebarRowPanel), new FrameworkPropertyMetadata(false, FrameworkPropertyMetadataOptions.AffectsArrange));

    public int Depth
    {
        get => (int)GetValue(DepthProperty);
        set => SetValue(DepthProperty, value);
    }

    public bool Selected
    {
        get => (bool)GetValue(SelectedProperty);
        set => SetValue(SelectedProperty, value);
    }

    // 다 보일 때의 폭을 바란다. 목록은 가로로 굴리지 않으므로 넘치면 목록의 폭을 받는다.
    protected override Size MeasureOverride(Size available)
    {
        double width = Depth * Step, height = 0;
        for (var i = 0; i < InternalChildren.Count; i++)
        {
            var child = InternalChildren[i];
            child.Measure(new Size(double.PositiveInfinity, available.Height));
            if (i > 0) width += child.DesiredSize.Width;
            height = Math.Max(height, child.DesiredSize.Height);
        }
        return new Size(double.IsInfinity(available.Width) ? width : Math.Min(width, available.Width), height);
    }

    protected override Size ArrangeOverride(Size final)
    {
        if (InternalChildren.Count < 3) return final;
        UIElement marker = InternalChildren[0], arrow = InternalChildren[1], name = InternalChildren[2];
        var markerWidth = marker.DesiredSize.Width;
        var arrowWidth = arrow.DesiredSize.Width;
        var (indent, elided) = SidebarRow.Indent(Depth, Step, arrowWidth + name.DesiredSize.Width, final.Width, Selected, markerWidth);

        // 크기를 0으로 놓은 자식은 보이지 않는다.
        marker.Arrange(elided ? new Rect(indent - markerWidth, 0, markerWidth, final.Height) : new Rect());
        arrow.Arrange(new Rect(indent, 0, arrowWidth, final.Height));
        name.Arrange(new Rect(indent + arrowWidth, 0, Math.Max(0, final.Width - indent - arrowWidth), final.Height));
        return final;
    }
}

// 폴더를 줄 목록으로 펼쳐 둔다. 폴더는 펼칠 때 읽고, 파일 시스템을 감시하지는 않는다.
sealed class FileTree
{
    // Doom Emacs의 neotree가 숨기는 것들.
    static readonly Regex HiddenPattern = new(
        @"^\.(git|hg|svn|sync|export|attach|project|cask|yardoc|sass-cache)$|^(node_modules|vendor)$|\.(pyc|o|elc|lock|css\.map|class)$|~$|^#.*#$",
        RegexOptions.IgnoreCase);

    readonly HashSet<string> _expanded = new(StringComparer.OrdinalIgnoreCase);

    public string Root { get; private set; } = "";

    public List<FileTreeItem> Items { get; private set; } = [];

    public int Selected { get; private set; }

    public bool ShowHidden { get; private set; }

    // 편집 중인 문서. 굵게 표시한다.
    public string? Current { get; set; }

    public FileTreeItem? SelectedItem => Selected >= 0 && Selected < Items.Count ? Items[Selected] : null;

    public static string Normalize(string path) => Path.TrimEndingDirectorySeparator(Path.GetFullPath(path));

    public static bool SamePath(string a, string b) => string.Equals(a, b, StringComparison.OrdinalIgnoreCase);

    // path가 folder 자신이거나 그 안에 있는가.
    public static bool IsInside(string path, string folder)
    {
        if (SamePath(path, folder)) return true;

        var prefix = folder.EndsWith(Path.DirectorySeparatorChar) ? folder : folder + Path.DirectorySeparatorChar;
        return path.StartsWith(prefix, StringComparison.OrdinalIgnoreCase);
    }

    // 작업 폴더 밖의 파일을 열었을 때 대신 쓸 기준 폴더. Git 저장소 안이면 그 맨 위(.git이 있는 곳), 아니면 그 폴더 자신이다.
    public static string ProjectRoot(string folder)
    {
        for (var dir = Normalize(folder); dir is not null; dir = Path.GetDirectoryName(dir))
        {
            var marker = Path.Combine(dir, ".git");
            if (Directory.Exists(marker) || File.Exists(marker)) return dir;
        }
        return Normalize(folder);
    }

    public void SetRoot(string folder)
    {
        Root = Normalize(folder);
        Selected = 0;
        Refresh();
    }

    public void Refresh()
    {
        var selected = SelectedItem?.FullPath;
        var items = new List<FileTreeItem>();
        if (Root.Length > 0) AddFolder(items, Root, 0);
        Items = items;

        var index = selected is null ? -1 : items.FindIndex(item => SamePath(item.FullPath, selected));
        Selected = index >= 0 ? index : Math.Clamp(Selected, 0, Math.Max(items.Count - 1, 0));
    }

    void AddFolder(List<FileTreeItem> items, string folder, int depth)
    {
        var expanded = depth == 0 || _expanded.Contains(folder);
        var name = Path.GetFileName(folder);
        items.Add(new FileTreeItem(folder, name.Length > 0 ? name : folder, depth, true, expanded, false));
        if (!expanded) return;

        foreach (var entry in List(folder))
        {
            if (entry is DirectoryInfo) AddFolder(items, entry.FullName, depth + 1);
            else items.Add(new FileTreeItem(entry.FullName, entry.Name, depth + 1, false, false, Current is { } current && SamePath(entry.FullName, current)));
        }
    }

    IEnumerable<FileSystemInfo> List(string folder)
    {
        try
        {
            return new DirectoryInfo(folder).EnumerateFileSystemInfos()
                .Where(entry => ShowHidden || !IsHidden(entry))
                .OrderBy(entry => entry is DirectoryInfo ? 0 : 1)
                .ThenBy(entry => entry.Name, StringComparer.CurrentCultureIgnoreCase)
                .ToList();
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            // 읽을 수 없는 폴더는 비어 있는 것처럼 보여 준다.
            return [];
        }
    }

    static bool IsHidden(FileSystemInfo entry) => IsHiddenEntry(entry);

    public static bool IsHiddenEntry(FileSystemInfo entry) =>
        HiddenPattern.IsMatch(entry.Name) || (entry.Attributes & (FileAttributes.Hidden | FileAttributes.System)) != 0;

    public void ToggleHidden()
    {
        ShowHidden = !ShowHidden;
        Refresh();
    }

    public void Select(int index) => Selected = Math.Clamp(index, 0, Math.Max(Items.Count - 1, 0));

    public void SelectParent()
    {
        var parent = ParentIndex(Selected);
        if (parent >= 0) Selected = parent;
    }

    public int ParentIndex(int index)
    {
        for (var i = index - 1; i >= 0; i--)
        {
            if (Items[i].Depth < Items[index].Depth) return i;
        }
        return -1;
    }

    public void SetExpanded(string folder, bool expanded)
    {
        if (expanded) _expanded.Add(folder);
        else _expanded.Remove(folder);
        Refresh();
    }

    // 파일이 보이도록 위 폴더를 펼치고 그 줄을 고른다. 트리 밖의 파일이면 false.
    public bool Reveal(string path)
    {
        if (Root.Length == 0) return false;

        var full = Normalize(path);
        if (!IsInside(full, Root)) return false;

        for (var dir = Path.GetDirectoryName(full); dir is not null && IsInside(dir, Root) && !SamePath(dir, Root); dir = Path.GetDirectoryName(dir))
        {
            _expanded.Add(dir);
        }
        Refresh();

        var index = Items.FindIndex(item => SamePath(item.FullPath, full));
        if (index >= 0) Selected = index;
        return index >= 0;
    }

    // 옮기거나 이름을 바꾼 폴더가 펼쳐져 있었으면 새 경로에서도 펼친다.
    public void Moved(string from, string to)
    {
        foreach (var folder in _expanded.Where(folder => IsInside(folder, from)).ToList())
        {
            _expanded.Remove(folder);
            _expanded.Add(to + folder[from.Length..]);
        }
    }
}

static class TextFile
{
    // UTF-8(또는 BOM이 있는 유니코드) 글만 읽는다. 다른 인코딩을 읽으면 글자가 깨지고, 그대로 저장하면 원본까지 망가진다.
    public static string? Read(string path)
    {
        using var reader = new StreamReader(path, new UTF8Encoding(false, throwOnInvalidBytes: true), detectEncodingFromByteOrderMarks: true);
        try
        {
            var text = reader.ReadToEnd();
            return text.Contains('\0') ? null : text;
        }
        catch (DecoderFallbackException)
        {
            return null;
        }
    }
}

static class RecycleBin
{
    const uint FO_DELETE = 3;
    const ushort FOF_NOCONFIRMATION = 0x0010;
    const ushort FOF_ALLOWUNDO = 0x0040;
    const ushort FOF_SILENT = 0x0004;
    const ushort FOF_NOERRORUI = 0x0400;

    // 휴지통에 넣지 못하고 지워야 할 때(네트워크 드라이브, 너무 큰 파일)는 Windows가 경고창으로 묻는다.
    const ushort FOF_WANTNUKEWARNING = 0x4000;

    // 휴지통으로 보낸다. 실패했거나 사용자가 경고창에서 취소했으면 false.
    public static bool Send(string path)
    {
        var operation = new SHFILEOPSTRUCT
        {
            wFunc = FO_DELETE,
            pFrom = path + "\0\0",
            fFlags = (ushort)(FOF_ALLOWUNDO | FOF_NOCONFIRMATION | FOF_SILENT | FOF_NOERRORUI | FOF_WANTNUKEWARNING),
        };
        return SHFileOperationW(ref operation) == 0 && !operation.fAnyOperationsAborted && !File.Exists(path) && !Directory.Exists(path);
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct SHFILEOPSTRUCT
    {
        public IntPtr hwnd;
        public uint wFunc;
        public string pFrom;
        public string? pTo;
        public ushort fFlags;
        [MarshalAs(UnmanagedType.Bool)] public bool fAnyOperationsAborted;
        public IntPtr hNameMappings;
        public string? lpszProgressTitle;
    }

    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    static extern int SHFileOperationW(ref SHFILEOPSTRUCT operation);
}
