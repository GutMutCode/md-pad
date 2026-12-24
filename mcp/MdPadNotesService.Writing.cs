using System.IO;
using MdPad;

namespace MdPad.Mcp;

// 글쓰기를 돕는 도구: 읽다가 걸린 곳에 메모 붙이기, 원고의 단어를 설정 노트에서 찾기, 대화에서 나온 생각 쌓기.
sealed partial class MdPadNotesService
{
    public (object? Result, string? Error) AddReadingNote(string? pathInput, string comment, string? quoteInput)
    {
        if (string.IsNullOrWhiteSpace(comment)) return (null, "메모(comment)를 입력하세요.");
        var (source, text, live, error) = SourceText(pathInput);
        if (error is not null || source is null || text is null) return (null, error);
        if (ReadingNotes.IsNotesFile(source)) return (null, "읽기 메모 노트입니다. 메모를 붙일 원래 글의 경로를 지정하세요.");

        var quote = (quoteInput ?? "").Trim();
        if (quote.Contains('\n')) return (null, "quote는 글의 한 줄 안에서 고르세요.");
        if (quote.Length == 0 && live is { SelectionLength: > 0 })
            quote = ReadingNotes.QuoteAt(text, Math.Clamp(live.SelectionStart, 0, text.Length), Math.Min(live.SelectionLength, text.Length - Math.Clamp(live.SelectionStart, 0, text.Length)));
        var line = 0;
        if (quote.Length > 0)
        {
            var at = text.IndexOf(quote, StringComparison.Ordinal);
            if (at < 0) return (null, $"글에 '{Shorten(quote)}'이(가) 없습니다. read_note나 get_active_editor로 읽은 글자 그대로 인용하세요.");
            if (text.IndexOf(quote, at + 1, StringComparison.Ordinal) >= 0)
                return (null, $"'{Shorten(quote)}'이(가) 여러 곳에 있습니다. 한 곳만 맞도록 앞뒤 글까지 인용하세요.");
            line = new Outline.Map(text).Locate(at) + 1;
        }

        var path = ReadingNotes.PathFor(source);
        var (existing, problem) = ReadOrEmpty(path);
        if (existing is null) return (null, problem);

        File.WriteAllText(path, ReadingNotes.Add(existing, source, text, quote, comment), Utf8NoBom);
        var reloaded = NotifyChanged(path);
        return (new { path = ToRelative(path), source = ToRelative(source), quote, line, reloaded_in_app = reloaded }, null);
    }

    public (object? Result, string? Error) FindSetting(string? pathInput, string word)
    {
        if (string.IsNullOrWhiteSpace(word)) return (null, "찾을 단어(word)를 입력하세요.");
        var (source, _, _, error) = SourceText(pathInput);
        if (error is not null || source is null) return (null, error);

        var files = SettingTerms.FilesFor(source, NotesRoot, CancellationToken.None);
        var found = SettingTerms.Find(source, NotesRoot, word, CancellationToken.None);
        return (new
        {
            word,
            settings_files = files.Select(ToRelative),
            total = found.Count,
            items = found.Take(30).Select(term => new { term = term.Term, text = term.Body, heading = term.Heading, path = ToRelative(term.Hit.Path), line = term.Hit.Line + 1 }),
        }, null);
    }

    public (object? Result, string? Error) RecordIdea(string text, string? kindInput, string? speaker, string? about)
    {
        if (string.IsNullOrWhiteSpace(text)) return (null, "적을 생각(text)을 입력하세요.");
        var kind = string.IsNullOrWhiteSpace(kindInput) ? "idea" : kindInput.Trim().ToLowerInvariant();
        if (kind is not ("idea" or "decision" or "question")) return (null, "kind는 idea, decision, question 중 하나입니다.");
        if (speaker?.Trim().ToLowerInvariant() is not ("user" or "ai")) return (null, "speaker는 user나 ai입니다. 누가 꺼낸 말인지 적으세요.");
        var fromAi = speaker.Trim().Equals("ai", StringComparison.OrdinalIgnoreCase);

        // 쓰고 있는 글의 폴더에 쌓아, 작품마다 따로 모이게 한다.
        var folder = NotesRoot;
        if (!string.IsNullOrWhiteSpace(about))
        {
            var (full, error) = ResolveNotePath(about);
            if (error is not null || full is null) return (null, error);
            if (Directory.Exists(full)) folder = full;
            else if (File.Exists(full)) folder = Path.GetDirectoryName(full)!;
            else return (null, $"about의 노트나 폴더를 찾을 수 없습니다: {ToRelative(full)}");
        }

        var path = Path.Combine(folder, IdeaNotes.FileName);
        var (existing, problem) = ReadOrEmpty(path);
        if (existing is null) return (null, problem);

        var line = IdeaNotes.Line(text, kind, fromAi);
        var updated = IdeaNotes.Add(existing, line, DateTime.Now);
        var reloaded = false;
        if (updated is not null)
        {
            Directory.CreateDirectory(folder);
            File.WriteAllText(path, updated, Utf8NoBom);
            reloaded = NotifyChanged(path);
        }
        return (new { path = ToRelative(path), line, added = updated is not null, reloaded_in_app = reloaded }, null);
    }

    // 장면을 고쳐 쓰기 전의 글을 남긴다. draft를 주면 아직 글에 넣지 않은 초안을 남긴다.
    public (object? Result, string? Error) SaveVersion(string? pathInput, string? headingQuery, string? draft, string? title)
    {
        var (source, text, live, error) = SourceText(pathInput);
        if (error is not null || source is null || text is null) return (null, error);
        if (SceneVersions.IsVersion(source)) return (null, "남겨 둔 버전 파일입니다. 원래 글의 경로를 지정하세요.");

        string body, name;
        if (!string.IsNullOrWhiteSpace(draft))
        {
            if ((string.IsNullOrWhiteSpace(title) ? headingQuery : title) is not { } given || string.IsNullOrWhiteSpace(given)) return (null, "초안(text)을 남길 때는 장면의 제목(title)을 지정하세요.");
            (body, name) = (draft, given);
        }
        else if (!string.IsNullOrWhiteSpace(headingQuery))
        {
            var (heading, problem) = FindHeading(ExtractHeadings(SplitLines(text)), headingQuery);
            if (heading is null) return (null, problem);
            var scene = SceneVersions.SceneAt(text, LineSpans(text)[heading.Line - 1].Start);
            (body, name) = (text.Substring(scene.Start, scene.Length), scene.Title);
        }
        else
        {
            var scene = live is null ? (Start: 0, text.Length, Title: SceneVersions.Whole) : SceneVersions.SceneAt(text, Math.Clamp(live.CaretOffset, 0, text.Length));
            (body, name) = (text.Substring(scene.Start, scene.Length), scene.Title);
        }

        var (version, added) = SceneVersions.Save(source, name, body, DateTime.Now);
        if (added) NotifyChanged(version.Path);
        return (new { path = ToRelative(version.Path), source = ToRelative(source), title = version.Title, added }, null);
    }

    public (object? Result, string? Error) ListVersions(string? pathInput)
    {
        var (source, _, _, error) = SourceText(pathInput);
        if (error is not null || source is null) return (null, error);
        source = SceneVersions.SourceOf(source) ?? source;
        var versions = SceneVersions.List(source);
        return (new
        {
            source = ToRelative(source),
            total = versions.Count,
            versions = versions.Take(50).Select(version => new { path = ToRelative(version.Path), time = version.Time.ToString("yyyy-MM-dd HH:mm:ss"), title = version.Title }),
        }, null);
    }

    public (object? Result, string? Error) CompareVersion(string pathInput)
    {
        var (full, error) = ResolveNotePath(pathInput);
        if (error is not null || full is null) return (null, error);
        if (!SceneVersions.IsVersion(full) || !File.Exists(full)) return (null, "남겨 둔 버전 파일이 아닙니다. list_versions로 경로를 찾으세요.");
        if (AppBridge.Send(new BridgeRequest("compare", Path: full), timeoutMs: 3000) is not { } response) return (null, "MdPad 앱이 실행 중이 아닙니다.");
        return response.Ok ? (new { message = response.Message, source = ToRelative(SceneVersions.SourceOf(full)!) }, null) : (null, response.Error);
    }

    public (object? Result, string? Error) GetWritingRules(string? pathInput)
    {
        var (source, _, _, error) = SourceText(pathInput);
        if (error is not null || source is null) return (null, error);
        var files = WritingRules.FilesFor(source, NotesRoot, CancellationToken.None);
        return (new
        {
            rules_files = files.Select(ToRelative),
            rules = files.SelectMany(file => (ReadUtf8(file) is { } text ? WritingRules.ReadSections(text) : [])
                .SelectMany(section => section.Rules.Select(rule => new
                {
                    title = rule.Title,
                    details = rule.Details,
                    section = section.Title,
                    // 이 규칙이 나온 노트. 주소는 규칙 노트 기준이다.
                    sources = section.Sources.Concat(rule.Links).Select(link => new { text = link.Text, target = link.Target }),
                    path = ToRelative(file),
                    line = rule.Line + 1,
                }))),
        }, null);
    }

    // 경로를 주지 않으면 앱에서 지금 보는 글이다. 지금 보는 글이면 저장하지 않은 글자까지 본다.
    (string? Full, string? Text, BridgeResponse? Live, string? Error) SourceText(string? pathInput)
    {
        var live = AppBridge.Send(new BridgeRequest("get_active"));
        string? full;
        if (string.IsNullOrWhiteSpace(pathInput))
        {
            if (live is not { Ok: true, Path: { } active }) return (null, null, null, "MdPad에서 보고 있는 저장된 글이 없습니다. path를 지정하세요.");
            full = active;
        }
        else
        {
            (full, var error) = ResolveNotePath(pathInput);
            if (error is not null || full is null) return (null, null, null, error);
        }
        if (!IsInside(full, NotesRoot)) return (null, null, null, $"글 폴더({NotesRoot}) 밖의 글에는 쓸 수 없습니다.");
        if (live is { Ok: true, Path: { } shown, Content: { } content } && SamePath(shown, full)) return (full, content, live, null);
        if (!File.Exists(full)) return (null, null, null, $"파일을 찾을 수 없습니다: {ToRelative(full)}");
        return ReadUtf8(full) is { } text ? (full, text, null, null) : (null, null, null, "UTF-8 텍스트 파일이 아닙니다.");
    }

    // 더해 쓸 노트의 글. 없으면 "". 저장하지 않은 편집이 있으면 막는다.
    (string? Text, string? Error) ReadOrEmpty(string path)
    {
        if (CheckUnsavedEdits(path) is { } unsaved) return (null, unsaved);
        if (!File.Exists(path)) return ("", null);
        return ReadUtf8(path) is { } text ? (text, null) : (null, "UTF-8 텍스트 파일이 아니라 수정할 수 없습니다.");
    }
}
