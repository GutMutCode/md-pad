using System.Globalization;
using System.IO;

namespace MdPad;

// 시작 대시보드의 한 줄(빠른 실행 항목 또는 최근 파일).
sealed record DashboardItem(
    string Id,
    char? Key,
    string Glyph,
    string GlyphColor,
    string Title,
    string Detail,
    string Shortcut,
    Action Action);

// 대시보드 표시 문자열 정리. 화면 없이 로직 테스트에서도 검증한다.
static class DashboardFormatting
{
    static readonly CultureInfo Korean = CultureInfo.GetCultureInfo("ko-KR");

    public static string TodayLabel(DateTime date) => date.ToString("yyyy년 M월 d일 (ddd)", Korean);

    public static string ShortenHome(string path, string? home = null)
    {
        if (string.IsNullOrEmpty(path)) return "";
        var root = FileTree.Normalize(home ?? Environment.GetFolderPath(Environment.SpecialFolder.UserProfile));
        var normalized = FileTree.Normalize(path);
        if (FileTree.SamePath(normalized, root)) return "~";
        var prefix = root.EndsWith(Path.DirectorySeparatorChar) ? root : root + Path.DirectorySeparatorChar;
        if (normalized.StartsWith(prefix, StringComparison.OrdinalIgnoreCase))
            return "~" + Path.DirectorySeparatorChar + normalized[prefix.Length..];
        return normalized;
    }

    public static string SessionSummary(Session session)
    {
        if (session.Documents.Count == 0) return "";
        var index = session.Current is { } current && current >= 0 && current < session.Documents.Count ? current : 0;
        var first = Path.GetFileName(session.Documents[index].Path);
        return session.Documents.Count == 1 ? first : $"{first} 외 {session.Documents.Count - 1}개";
    }

    public static string FolderLabel(string filePath, string notesFolder, string? home = null)
    {
        var parent = Path.GetDirectoryName(filePath);
        if (string.IsNullOrEmpty(parent)) return "";
        var normalizedParent = FileTree.Normalize(parent);
        var normalizedNotes = FileTree.Normalize(notesFolder);
        if (FileTree.IsInside(normalizedParent, normalizedNotes))
        {
            var rel = Path.GetRelativePath(normalizedNotes, normalizedParent);
            return rel == "." ? "" : rel.Replace(Path.DirectorySeparatorChar, '/');
        }
        return ShortenHome(normalizedParent, home);
    }
}
