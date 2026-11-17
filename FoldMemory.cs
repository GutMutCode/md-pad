using System.IO;
using System.Text.Json;

namespace MdPad;

// 접힌 곳 하나. 위치 대신 접힘이 시작하는 줄(대개 제목)의 번호와 글, 숨긴 줄 수로 적는다.
// 다른 컴퓨터에서 위쪽을 고쳐 줄이 밀려도 같은 글의 줄을 찾아 다시 접는다.
sealed record SavedFold(int Line, int Lines, string Owner);

// 문서를 닫거나 끝낼 때의 접힘을 파일마다 기억했다가, 그 파일을 다시 열면 되살린다.
// 큰 문서를 접어 두고 쓰면 열 때마다 다시 접어야 했다. 오래 열지 않은 파일부터 잊는다.
sealed class FoldMemory(string file)
{
    const int MaxFiles = 500;

    sealed record Entry(string Path, List<SavedFold> Folds);

    List<Entry>? _entries;

    // 접힌 곳(문서 기준 위치)을 줄로 적는다. 접힘은 시작 줄의 끝에서 끝 줄의 끝까지다.
    public static List<SavedFold> Describe(string text, IEnumerable<(int Start, int End)> folds)
    {
        var map = new Outline.Map(text);
        var saved = new List<SavedFold>();
        foreach (var (start, end) in folds)
        {
            if (start < 0 || end > text.Length || end <= start) continue;

            var owner = map.Locate(start);
            var last = map.Locate(end);
            if (last <= owner) continue;

            var span = map.Spans[owner];
            saved.Add(new SavedFold(owner, last - owner, text[span.Start..span.End]));
        }
        return saved;
    }

    // 적어 둔 접힘을 이 글의 위치로 바꾼다. 그 줄의 글이 그대로면 그 줄, 아니면 같은 글의 가장 가까운 줄이다.
    // 같은 글의 줄이 없어졌으면 그 접힘은 버린다.
    public static List<(int Start, int End)> Locate(string text, IEnumerable<SavedFold> saved)
    {
        var spans = Outline.LineSpans(text);
        var found = new List<(int Start, int End)>();
        foreach (var fold in saved)
        {
            if (fold.Lines <= 0 || OwnerLine(text, spans, fold) is not { } owner) continue;

            var last = Math.Min(owner + fold.Lines, spans.Count - 1);
            if (last <= owner) continue;

            var range = (spans[owner].End, spans[last].End);
            if (!found.Contains(range)) found.Add(range);
        }
        return found;
    }

    static int? OwnerLine(string text, List<(int Start, int End)> spans, SavedFold fold)
    {
        string Line(int index) => text[spans[index].Start..spans[index].End];

        if (fold.Line < spans.Count && Line(fold.Line) == fold.Owner) return fold.Line;

        int? nearest = null;
        for (var i = 0; i < spans.Count; i++)
        {
            if (Line(i) == fold.Owner && (nearest is null || Math.Abs(i - fold.Line) < Math.Abs(nearest.Value - fold.Line))) nearest = i;
        }
        return nearest;
    }

    public List<SavedFold> For(string path) =>
        Entries().FirstOrDefault(entry => SamePath(entry.Path, path))?.Folds ?? [];

    // 접힌 곳이 없으면 잊는다. 다 펴 두고 닫은 파일은 다음에도 펴진 채로 열린다.
    public void Remember(string path, List<SavedFold> folds)
    {
        var entries = Entries();
        var had = entries.RemoveAll(entry => SamePath(entry.Path, path)) > 0;
        if (folds.Count == 0 && !had) return;

        if (folds.Count > 0) entries.Add(new Entry(path, folds));
        if (entries.Count > MaxFiles) entries.RemoveRange(0, entries.Count - MaxFiles);

        // 쓰지 못하면 접힘만 잊는다. 글과는 상관없으므로 알리지 않는다.
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(file)!);
            File.WriteAllText(file, JsonSerializer.Serialize(entries));
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
        }
    }

    List<Entry> Entries()
    {
        if (_entries is not null) return _entries;

        try
        {
            _entries = File.Exists(file) ? JsonSerializer.Deserialize<List<Entry>>(File.ReadAllText(file)) ?? [] : [];
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or JsonException)
        {
            _entries = [];
        }
        return _entries;
    }

    static bool SamePath(string a, string b) => string.Equals(a, b, StringComparison.OrdinalIgnoreCase);
}
