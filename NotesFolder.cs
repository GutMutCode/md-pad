using System.IO;

namespace MdPad;

// 새 글을 저장하는 기본 폴더. 문서 폴더 안의 MdPad이고, 문서 폴더가 OneDrive 안에 있으면 사용자 폴더 안의 MdPad다.
// Windows는 OneDrive 백업을 켜면 문서 폴더를 OneDrive 안으로 옮기는데, 글 폴더를 Git으로 관리하면
// OneDrive가 .git을 동기화하다 충돌을 낼 수 있어서 피한다. macOS 앱의 NotesFolder와 같다.
static class NotesFolder
{
    const string Name = "MdPad";

    // oneDrives는 OneDrive 폴더들이다. 그 밖에 "OneDrive"로 시작하는 폴더("OneDrive - 회사" 등) 안이어도 피한다.
    public static string Choose(string documents, string home, IEnumerable<string?> oneDrives)
    {
        var synced = oneDrives.Any(root => !string.IsNullOrEmpty(root) && FileTree.IsInside(documents, root))
            || documents.Split(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar)
                .Any(part => part.StartsWith("OneDrive", StringComparison.OrdinalIgnoreCase));
        return Path.Combine(documents.Length == 0 || synced ? home : documents, Name);
    }

    // 사용자가 고른 글 폴더(Git 동기화 설정). 없으면 문서 폴더의 MdPad다. 앱이 켤 때 설정에서 읽어 둔다.
    public static string? Chosen { get; set; }

    // 테스트가 사용자의 폴더를 건드리지 않도록 MDPAD_NOTES_DIR로 폴더를 바꿀 수 있다.
    public static string Current => Environment.GetEnvironmentVariable("MDPAD_NOTES_DIR") is { Length: > 0 } custom
        ? custom
        : Chosen is { Length: > 0 } chosen ? chosen : Standard;

    // 고르지 않았을 때의 글 폴더.
    public static string Standard => Choose(
            Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments),
            Environment.GetFolderPath(Environment.SpecialFolder.UserProfile),
            [
                Environment.GetEnvironmentVariable("OneDrive"),
                Environment.GetEnvironmentVariable("OneDriveConsumer"),
                Environment.GetEnvironmentVariable("OneDriveCommercial"),
            ]);

    // 날짜 노트를 모으는 글 폴더 안의 폴더.
    public const string DailyFolder = "노트";

    // 그날의 날짜 노트: 글 폴더\노트\20261118.md. 주제와 상관없는 하루 노트다.
    public static string DailyNote(string notes, DateTime date) => Path.Combine(notes, DailyFolder, $"{date:yyyyMMdd}.md");

    // 제목 한 줄로 만드는 새 노트. "카론의 노래"는 folder\카론의_노래.md이고 제목은 "카론의 노래"다.
    // 파일 이름은 지금 노트들처럼 띄어쓰기를 _로 바꾸고 파일 이름에 못 쓰는 글자(? : 등)는 뺀다. 제목은 그대로 둔다.
    // "스토리/악역"처럼 쓰면 그 하위 폴더에 만든다. 글 폴더 밖으로 나가지 않도록 ..은 무시한다. 이름이 없으면 null.
    public static (string Path, string Title)? NewNote(string folder, string typed)
    {
        var parts = typed.Replace('\\', '/').Split('/').Select(part => part.Trim()).Where(part => part.Length > 0).ToList();
        if (parts.Count == 0) return null;

        var title = parts[^1];
        if (title.EndsWith(".md", StringComparison.OrdinalIgnoreCase)) title = title[..^3].Trim();
        var name = FileName(string.Join('_', title.Split(' ', StringSplitOptions.RemoveEmptyEntries)));
        if (name.Length == 0) return null;

        var folders = parts.SkipLast(1).Select(FileName).Where(part => part.Length > 0 && part != "..");
        return (Path.Combine([folder, .. folders, name + ".md"]), title);
    }

    static string FileName(string text) => new string(text.Where(c => !Path.GetInvalidFileNameChars().Contains(c)).ToArray()).Trim().Trim('.');

    // 대화 상자와 사이드바가 그 폴더에서 시작하도록 없으면 만든다. 만들지 못하면 사용자 폴더다.
    public static string Ensure()
    {
        var folder = Current;
        try
        {
            Directory.CreateDirectory(folder);
            return folder;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            return Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        }
    }
}
