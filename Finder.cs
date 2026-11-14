using System.IO;

namespace MdPad;

// 찾기 창의 한 줄. Value는 고른 뒤에 쓸 값이고, Words는 보이지 않지만 찾을 때 함께 보는 말이다.
sealed record PickerItem(string Label, string Detail, object? Value, string Words = "")
{
    public string SearchText => string.Join(' ', new[] { Label, Detail, Words }.Where(part => part.Length > 0));

    // UI Automation이 이 글을 항목 이름으로 쓴다.
    public override string ToString() => Label;
}

// 입력하는 대로 후보를 줄이는 기준. 공백으로 나눈 조각은 순서와 상관없이 모두 맞아야 한다.
// 이어져 있으면 점수가 높고, 글자가 순서대로만 있어도 맞는 것으로 친다. 한글은 초성과 조합 중인 글자도 맞춘다.
static class FuzzyMatch
{
    const string Initials = "ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ";

    // 맞지 않으면 -1.
    public static int Score(string text, string query)
    {
        var total = 0;
        foreach (var part in query.Split(' ', StringSplitOptions.RemoveEmptyEntries))
        {
            var score = ScorePart(text, part);
            if (score < 0) return -1;
            total += score;
        }
        return total;
    }

    static int ScorePart(string text, string part)
    {
        var index = text.IndexOf(part, StringComparison.OrdinalIgnoreCase);
        if (index >= 0)
        {
            var atWordStart = index == 0 || !char.IsLetterOrDigit(text[index - 1]);
            return 2000 - Math.Min(index, 500) + (atWordStart ? 500 : 0);
        }

        // 순서대로만 있는 경우. 띄엄띄엄할수록 낮다.
        var position = 0;
        var gaps = 0;
        foreach (var c in part)
        {
            var found = position;
            while (found < text.Length && !Matches(text[found], c)) found++;
            if (found >= text.Length) return -1;

            gaps += found - position;
            position = found + 1;
        }
        return Math.Max(1, 1000 - gaps);
    }

    static bool Matches(char textChar, char queryChar)
    {
        if (char.ToUpperInvariant(textChar) == char.ToUpperInvariant(queryChar)) return true;
        if (textChar is < '가' or > '힣') return false;

        // 초성만 입력한 경우.
        var initial = Initials.IndexOf(queryChar);
        if (initial >= 0) return (textChar - '가') / 588 == initial;

        // 받침을 아직 입력하지 않은 조합 중인 글자.
        if (queryChar is < '가' or > '힣') return false;
        return (queryChar - '가') % 28 == 0 && (textChar - '가') / 28 == (queryChar - '가') / 28;
    }
}

// 찾기 창의 상태. 화면과 분리되어 있어 로직 테스트로 확인한다.
sealed class PickerModel
{
    const int MaxResults = 300;

    List<PickerItem> _items = [];

    public string Query { get; private set; } = "";

    public List<PickerItem> Results { get; private set; } = [];

    public int Selected { get; private set; }

    // 전체 후보 수. 표시 개수를 넘을 수 있다.
    public int MatchCount { get; private set; }

    public PickerItem? SelectedItem => Selected >= 0 && Selected < Results.Count ? Results[Selected] : null;

    public void SetItems(List<PickerItem> items)
    {
        _items = items;
        Refilter();
    }

    public void SetQuery(string query)
    {
        Query = query;
        Refilter();
    }

    // 폴더 검색처럼 입력에 따라 후보를 새로 만드는 경우. 이미 걸러졌으므로 그대로 보여 준다.
    public void SetFilteredItems(List<PickerItem> items)
    {
        _items = items;
        MatchCount = items.Count;
        Results = items.Take(MaxResults).ToList();
        Selected = 0;
    }

    public void Select(int index)
    {
        if (index >= 0 && index < Results.Count) Selected = index;
    }

    public void Move(int delta)
    {
        if (Results.Count == 0) return;

        // 맨 끝에서 더 가면 반대쪽으로 돌아간다.
        Selected = (Selected + delta % Results.Count + Results.Count) % Results.Count;
    }

    void Refilter()
    {
        if (Query.Trim().Length == 0)
        {
            MatchCount = _items.Count;
            Results = _items.Take(MaxResults).ToList();
        }
        else
        {
            var matched = _items
                .Select(item => (item, score: FuzzyMatch.Score(item.SearchText, Query)))
                .Where(pair => pair.score >= 0)
                .OrderByDescending(pair => pair.score)
                .ThenBy(pair => pair.item.Label.Length)
                .Select(pair => pair.item)
                .ToList();
            MatchCount = matched.Count;
            Results = matched.Take(MaxResults).ToList();
        }
        Selected = 0;
    }
}

// 작업 폴더의 파일 목록과 내용 검색. 사이드바와 같은 것을 숨긴다.
static class ProjectFiles
{
    const int MaxFiles = 20000;
    const long MaxSearchedFileSize = 5 * 1024 * 1024;

    public static List<string> List(string root, CancellationToken token)
    {
        var files = new List<string>();
        var pending = new Stack<string>();
        pending.Push(root);
        while (pending.Count > 0 && files.Count < MaxFiles)
        {
            token.ThrowIfCancellationRequested();
            var folder = pending.Pop();
            try
            {
                foreach (var entry in new DirectoryInfo(folder).EnumerateFileSystemInfos())
                {
                    if (FileTree.IsHiddenEntry(entry)) continue;

                    if (entry is DirectoryInfo) pending.Push(entry.FullName);
                    else files.Add(entry.FullName);
                }
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
                // 읽을 수 없는 폴더는 건너뛴다.
            }
        }
        files.Sort(StringComparer.CurrentCultureIgnoreCase);
        return files;
    }

    // 폴더의 글에서 찾는다. UTF-8 텍스트가 아니거나 너무 큰 파일은 건너뛴다. 찾은 곳을 limit개까지 돌려준다.
    public static List<SearchHit> Search(string root, string query, int limit, CancellationToken token)
    {
        var hits = new List<SearchHit>();
        if (query.Length == 0) return hits;

        foreach (var file in List(root, token))
        {
            token.ThrowIfCancellationRequested();
            string? text;
            try
            {
                if (new FileInfo(file).Length > MaxSearchedFileSize) continue;
                text = TextFile.Read(file);
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
                continue;
            }
            if (text is null) continue;

            var found = TextSearch.FindAll(text, query);
            if (found.Count == 0) continue;

            var spans = Outline.LineSpans(text);
            var line = 0;
            foreach (var index in found)
            {
                while (line + 1 < spans.Count && spans[line + 1].Start <= index) line++;

                hits.Add(new SearchHit(file, line, index - spans[line].Start, text[spans[line].Start..spans[line].End].Trim()));
                if (hits.Count >= limit) return hits;
            }
        }
        return hits;
    }
}

sealed record SearchHit(string Path, int Line, int Column, string Text);

// 최근에 연 파일. 새로 연 것이 맨 앞에 온다.
sealed class RecentFiles(string file)
{
    const int MaxEntries = 50;

    public List<string> Load()
    {
        try
        {
            return File.ReadAllLines(file).Where(line => line.Length > 0).ToList();
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            return [];
        }
    }

    public void Add(string path)
    {
        var entries = Load();
        entries.RemoveAll(entry => FileTree.SamePath(entry, path));
        entries.Insert(0, path);
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(file)!);
            File.WriteAllLines(file, entries.Take(MaxEntries));
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            // 기억하지 못해도 편집에는 지장이 없다.
        }
    }

    // 지금 있는 파일만.
    public List<string> Existing() => Load().Where(File.Exists).ToList();
}
