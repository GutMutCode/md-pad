using System.Globalization;
using System.IO;
using System.Text;

namespace MdPad;

// 남겨 둔 버전 하나. Title은 장면의 제목(파일 이름으로 쓸 수 있게 바꾼 것)이다.
sealed record SceneVersion(string Path, DateTime Time, string Title);

// 장면을 고쳐 쓰기 전의 글을 남긴다. 글 옆의 _버전/글이름/ 폴더에 버전마다 파일 하나로 두어, 보통 노트처럼 열고 GitHub에도 올라간다.
static class SceneVersions
{
    public const string FolderName = "_버전";

    // 구역이 아니라 글 전체를 남겼을 때의 제목.
    public const string Whole = "전체";

    const string TimeFormat = "yyyy-MM-dd_HHmmss";
    const int MaxTitle = 40;

    public static string FolderFor(string source) =>
        Path.Combine(Path.GetDirectoryName(source)!, FolderName, Path.GetFileNameWithoutExtension(source));

    // 버전 파일이면 어느 글의 버전인지. 아니면 null.
    public static string? SourceOf(string path)
    {
        if (Path.GetDirectoryName(path) is not { } folder || Path.GetDirectoryName(folder) is not { } versions) return null;
        if (Path.GetFileName(versions) != FolderName || Path.GetDirectoryName(versions) is not { } home) return null;
        return Path.Combine(home, Path.GetFileName(folder) + ".md");
    }

    public static bool IsVersion(string path) => SourceOf(path) is not null;

    // 커서가 있는 장면(하위 제목 포함). 제목 아래가 아니면 글 전체다.
    public static (int Start, int Length, string Title) SceneAt(string text, int index) =>
        NoteLinks.SectionAt(text, index) is { Title.Length: > 0 } section ? (section.Start, section.Length, section.Title) : (0, text.Length, Whole);

    // title 버전과 견줄 자리. 같은 제목의 장면이 없으면 글 전체다.
    public static (int Start, int Length) Counterpart(string text, string title)
    {
        var map = new Outline.Map(text);
        foreach (var (line, _) in map.Headings)
        {
            if (NoteLinks.SectionAt(text, map.Spans[line].Start) is { } section && SafeTitle(section.Title) == title) return (section.Start, section.Length);
        }
        return (0, text.Length);
    }

    public static string SafeTitle(string title)
    {
        var invalid = Path.GetInvalidFileNameChars();
        var safe = new StringBuilder();
        foreach (var c in title.Trim())
        {
            if (!invalid.Contains(c) && !char.IsWhiteSpace(c)) safe.Append(c);
            else if (safe.Length > 0 && safe[^1] != '_') safe.Append('_');
        }
        if (safe.Length > MaxTitle) safe.Length = char.IsHighSurrogate(safe[MaxTitle - 1]) ? MaxTitle - 1 : MaxTitle;
        var name = safe.ToString().Trim('_', '.');
        return name.Length > 0 ? name : Whole;
    }

    // 새것부터.
    public static List<SceneVersion> List(string source)
    {
        var folder = FolderFor(source);
        if (!Directory.Exists(folder)) return [];
        return Directory.EnumerateFiles(folder, "*.md")
            .Select(Read)
            .OfType<SceneVersion>()
            .OrderByDescending(version => version.Time)
            .ThenByDescending(version => version.Path, StringComparer.Ordinal)
            .ToList();
    }

    public static SceneVersion? Read(string path)
    {
        var name = Path.GetFileNameWithoutExtension(path);
        if (name.Length <= TimeFormat.Length + 1 || name[TimeFormat.Length] != '_') return null;
        return DateTime.TryParseExact(name[..TimeFormat.Length], TimeFormat, CultureInfo.InvariantCulture, DateTimeStyles.None, out var time)
            ? new SceneVersion(path, time, name[(TimeFormat.Length + 1)..])
            : null;
    }

    // 버전을 남긴다. 같은 장면의 마지막 버전과 글이 같으면 새로 만들지 않고 그것을 돌려준다.
    public static (SceneVersion Version, bool Added) Save(string source, string title, string text, DateTime now)
    {
        var safe = SafeTitle(title);
        var body = text.Replace("\r\n", "\n").Trim('\n') + "\n";
        if (List(source).FirstOrDefault(version => version.Title == safe) is { } last && TextFile.Read(last.Path)?.Replace("\r\n", "\n") == body) return (last, false);

        var folder = FolderFor(source);
        Directory.CreateDirectory(folder);

        // 같은 초에 두 번 남겨도 앞의 것을 덮어쓰지 않는다.
        for (var time = now; ; time = time.AddSeconds(1))
        {
            var path = Path.Combine(folder, $"{time.ToString(TimeFormat, CultureInfo.InvariantCulture)}_{safe}.md");
            if (File.Exists(path)) continue;
            using (var stream = new FileStream(path, FileMode.CreateNew, FileAccess.Write)) stream.Write(new UTF8Encoding(false).GetBytes(body));
            return (Read(path)!, true);
        }
    }
}
