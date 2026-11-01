using System.IO;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace MdPad;

// 복사본과 함께 남기는 문서 정보. BaseHash는 문서를 열거나 저장한 때의 파일 내용이다.
sealed record RecoveryInfo(string? Path, string Newline, string? BaseHash);

// 저장하지 않은 글의 복사본. 프로그램이 꺼지거나 정전이 나도 글이 남도록 별도 폴더에 쓰고, 원본 파일은 건드리지 않는다.
// 창마다 잠금 파일을 쥐고 있으므로, 잠금을 얻을 수 있는 복사본은 주인 창이 사라진 것이다.
sealed class RecoveryStore(string folder) : IDisposable
{
    readonly string _folder = folder;
    readonly string _id = Guid.NewGuid().ToString("N");
    FileStream? _lock;
    Task _queue = Task.CompletedTask;
    bool _hasCopy;

    // 복사본을 쓰지 못했거나 다시 쓸 수 있게 되었을 때.
    public event Action? ErrorChanged;

    public string? LastError { get; private set; }

    public void Save(string text, RecoveryInfo info)
    {
        _hasCopy = true;
        Enqueue(() =>
        {
            Directory.CreateDirectory(_folder);
            _lock ??= new FileStream(LockPath(_folder, _id), FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
            WriteSafely(TextPath(_folder, _id), Encoding.UTF8.GetBytes(text));
            WriteSafely(InfoPath(_folder, _id), JsonSerializer.SerializeToUtf8Bytes(info));
        });
    }

    public void Clear()
    {
        if (!_hasCopy) return;

        _hasCopy = false;
        Enqueue(() => DeleteCopy(_folder, _id));
    }

    // 지금까지 맡은 일이 끝나기를 기다린다.
    public void Flush() => _queue.Wait(TimeSpan.FromSeconds(5));

    // 잠금만 푼다. Clear 하지 않은 복사본은 남아서 다음 실행 때 복구할 수 있다.
    public void Dispose()
    {
        Flush();
        _lock?.Dispose();
        _lock = null;
        if (!_hasCopy) TryDelete(LockPath(_folder, _id));
    }

    // 글을 쓰는 동안 화면이 멈추지 않도록 순서대로 뒤에서 처리한다.
    void Enqueue(Action action)
    {
        _queue = _queue.ContinueWith(_ =>
        {
            string? error = null;
            try
            {
                action();
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
                error = ex.Message;
            }

            if (error == LastError) return;
            LastError = error;
            ErrorChanged?.Invoke();
        }, TaskScheduler.Default);
    }

    // 임시 파일에 다 쓰고 디스크에 내린 뒤 이름을 바꾼다. 쓰는 도중에 꺼져도 이전 복사본이 온전히 남는다.
    static void WriteSafely(string path, byte[] bytes)
    {
        var temporary = path + ".tmp";
        using (var stream = new FileStream(temporary, FileMode.Create, FileAccess.Write, FileShare.None))
        {
            stream.Write(bytes);
            stream.Flush(flushToDisk: true);
        }
        File.Move(temporary, path, overwrite: true);
    }

    public static string Hash(string text) =>
        Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(text.Replace("\r\n", "\n"))));

    // 주인이 사라진 복사본을 오래된 순서로 찾아 잠근다.
    public static List<RecoveredDocument> FindOrphans(string folder)
    {
        var found = new List<RecoveredDocument>();
        if (!Directory.Exists(folder)) return found;

        foreach (var file in Directory.GetFiles(folder, "*.md").OrderBy(File.GetLastWriteTimeUtc))
        {
            if (Claim(folder, Path.GetFileNameWithoutExtension(file)) is { } orphan) found.Add(orphan);
        }
        RemoveLeftovers(folder);
        return found;
    }

    // 주인이 없으면 잠그고 읽는다. 주인이 살아 있거나 읽을 수 없으면 null.
    public static RecoveredDocument? Claim(string folder, string id)
    {
        FileStream held;
        try
        {
            held = new FileStream(LockPath(folder, id), FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            return null;
        }

        try
        {
            var text = File.ReadAllText(TextPath(folder, id));
            return new RecoveredDocument(folder, id, text, ReadInfo(folder, id), File.GetLastWriteTime(TextPath(folder, id)), held);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            held.Dispose();
            return null;
        }
    }

    static RecoveryInfo ReadInfo(string folder, string id)
    {
        try
        {
            if (JsonSerializer.Deserialize<RecoveryInfo>(File.ReadAllBytes(InfoPath(folder, id))) is { } info) return info;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or JsonException)
        {
            // 정보를 잃어도 글은 살린다. 제목 없는 글로 복구한다.
        }
        return new RecoveryInfo(null, "\n", null);
    }

    // 글이 없는 잠금 파일, 정보 파일, 임시 파일은 쓸 일이 없다. 주인이 살아 있으면 지금 쓰는 중일 수 있으므로 그대로 둔다.
    static void RemoveLeftovers(string folder)
    {
        foreach (var file in Directory.GetFiles(folder))
        {
            var id = Path.GetFileName(file).Split('.')[0];
            if (File.Exists(TextPath(folder, id)) || OwnerIsAlive(folder, id)) continue;

            TryDelete(file);
        }
    }

    static bool OwnerIsAlive(string folder, string id)
    {
        if (!File.Exists(LockPath(folder, id))) return false;

        try
        {
            using var held = new FileStream(LockPath(folder, id), FileMode.Open, FileAccess.ReadWrite, FileShare.None);
            return false;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            return true;
        }
    }

    internal static void DeleteCopy(string folder, string id)
    {
        File.Delete(TextPath(folder, id));
        File.Delete(InfoPath(folder, id));
        File.Delete(TextPath(folder, id) + ".tmp");
        File.Delete(InfoPath(folder, id) + ".tmp");
    }

    internal static void TryDelete(string path)
    {
        try
        {
            File.Delete(path);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            // 주인이 쥐고 있는 잠금 파일이거나 다른 프로그램이 쓰는 중이다. 다음에 다시 지운다.
        }
    }

    internal static string TextPath(string folder, string id) => Path.Combine(folder, id + ".md");

    internal static string InfoPath(string folder, string id) => Path.Combine(folder, id + ".json");

    internal static string LockPath(string folder, string id) => Path.Combine(folder, id + ".lock");
}

// 주인이 사라진 복사본 하나. 다루는 동안 잠가 두어서 다른 창이 같은 글을 복구하지 않는다.
sealed class RecoveredDocument(string folder, string id, string text, RecoveryInfo info, DateTime savedAt, FileStream held)
{
    public string Id { get; } = id;

    public string Text { get; } = text;

    public RecoveryInfo Info { get; } = info;

    public DateTime SavedAt { get; } = savedAt;

    public string TextFilePath => RecoveryStore.TextPath(folder, Id);

    // 파일 내용과 같거나 빈 글이면 살릴 것이 없다.
    public bool HasNothingNew()
    {
        if (Info.Path is null) return Text.Length == 0;

        return ReadOriginal() is { } original && RecoveryStore.Hash(original) == RecoveryStore.Hash(Text);
    }

    // 복사본을 만든 뒤로 원본 파일이 바뀌었는가. 그대로 저장하면 그 변경을 덮어쓰게 된다. 원본이 없어졌으면 덮어쓸 것이 없다.
    public bool OriginalChanged()
    {
        if (Info.Path is null || !File.Exists(Info.Path)) return false;

        return ReadOriginal() is not { } original || RecoveryStore.Hash(original) != Info.BaseHash;
    }

    public string? ReadOriginal()
    {
        if (Info.Path is null || !File.Exists(Info.Path)) return null;

        try
        {
            return TextFile.Read(Info.Path);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            return null;
        }
    }

    // 다음에 다시 물을 수 있게 잠금만 푼다.
    public void Release() => held.Dispose();

    // 복사본을 없앤다. sendToTrash를 주면 글은 그쪽으로 보내고, 실패하면 남겨 두고 false를 돌려준다.
    public bool Discard(Func<string, bool>? sendToTrash = null)
    {
        if (sendToTrash is not null && !sendToTrash(TextFilePath))
        {
            Release();
            return false;
        }

        try
        {
            RecoveryStore.DeleteCopy(folder, Id);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            Release();
            return false;
        }

        Release();
        RecoveryStore.TryDelete(RecoveryStore.LockPath(folder, Id));
        return true;
    }
}
