using System.IO;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace MdPad;

// 끝낼 때의 작업 상태. 다음에 켜면 그대로 다시 연다. 저장하지 않은 글은 자동 복구가 맡으므로 파일이 있는 문서만 담는다.
// macOS 앱도 같은 모양의 JSON(session.json)을 쓴다.
sealed record Session
{
    static readonly JsonSerializerOptions Options = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
        WriteIndented = true,
    };

    public List<SessionDocument> Documents { get; init; } = [];

    // Documents 안에서 보던 문서의 번호.
    public int? Current { get; init; }

    public bool SidebarOpen { get; init; }

    public bool Zen { get; init; }

    public bool ZenFullscreen { get; init; }

    public SessionWindow? Window { get; init; }

    // 읽지 못하면(처음 켰거나 파일이 망가졌으면) 없다. 없는 값은 처음 값으로 읽는다.
    public static Session? Load(string file)
    {
        try
        {
            return JsonSerializer.Deserialize<Session>(File.ReadAllText(file), Options);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or JsonException)
        {
            return null;
        }
    }

    public string ToJson() => JsonSerializer.Serialize(this, Options);

    // 그동안 지우거나 옮긴 파일은 뺀다. 보던 문서가 빠지면 남은 문서 중 그 앞의 것을 본다.
    public (Session Session, int Missing) Existing(Func<string, bool>? exists = null)
    {
        exists ??= File.Exists;
        var kept = new List<SessionDocument>();
        int? current = null;
        for (var index = 0; index < Documents.Count; index++)
        {
            if (!exists(Documents[index].Path)) continue;
            if (Current is { } at && index <= at) current = kept.Count;
            kept.Add(Documents[index]);
        }
        return (this with { Documents = kept, Current = kept.Count == 0 ? null : current ?? 0 }, Documents.Count - kept.Count);
    }
}

sealed record SessionDocument(string Path, int Caret);

// 창의 자리와 크기. 최대화했으면 최대화를 풀었을 때의 자리다.
sealed record SessionWindow(double Left, double Top, double Width, double Height, bool Maximized);
