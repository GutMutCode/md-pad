using System.IO;
using MdPad;

namespace MdPad.Mcp;

// 노트 사이를 잇는 도구: 가리키는 노트, 빈 체크박스, 구역을 새 노트로 빼기, 체크박스 표시. 논리는 앱과 같은 NoteLinks를 쓴다.
sealed partial class MdPadNotesService
{
    const int MaxItems = 500;

    public (object? Result, string? Error) GetBacklinks(string pathInput, int limit)
    {
        var (full, error) = ResolveNotePath(pathInput);
        if (error is not null || full is null) return (null, error);
        if (!File.Exists(full)) return (null, $"파일을 찾을 수 없습니다: {ToRelative(full)}");

        var hits = NoteLinks.Backlinks(NotesRoot, full, CancellationToken.None);
        return (new
        {
            path = ToRelative(full),
            total = hits.Count,
            backlinks = hits.Take(Math.Clamp(limit, 1, MaxItems))
                .Select(hit => new { path = ToRelative(hit.Path), line = hit.Line + 1, text = Shorten(hit.Text) }),
        }, null);
    }

    public (object? Result, string? Error) ListOpenCheckboxes(string? subfolder, string? query, int limit)
    {
        var scanRoot = NotesRoot;
        if (!string.IsNullOrWhiteSpace(subfolder))
        {
            var (full, error) = ResolveNotePath(subfolder, allowMissingExtension: false);
            if (error is not null || full is null) return (null, error);
            if (!Directory.Exists(full)) return (null, $"폴더를 찾을 수 없습니다: {ToRelative(full)}");
            scanRoot = full;
        }

        // 앱의 목록처럼 글, 노트 이름, 제목으로 거른다.
        var found = NoteLinks.OpenCheckboxes(scanRoot, NotesRoot, CancellationToken.None);
        if (!string.IsNullOrWhiteSpace(query))
        {
            found = found
                .Where(item => $"{item.Hit.Text} {ToRelative(item.Hit.Path)} {item.Heading}" is var words
                    && query.Split(' ', StringSplitOptions.RemoveEmptyEntries).All(part => words.Contains(part, StringComparison.OrdinalIgnoreCase)))
                .ToList();
        }
        return (new
        {
            total = found.Count,
            items = found.Take(Math.Clamp(limit, 1, MaxItems))
                .Select(item => new { path = ToRelative(item.Hit.Path), line = item.Hit.Line + 1, heading = item.Heading, text = item.Hit.Text }),
        }, null);
    }

    // 새 노트를 먼저 쓰고 원래 노트를 바꾼다. 원래 노트를 쓰지 못하면 방금 만든 새 노트를 지워 처음 상태로 둔다.
    public (object? Result, string? Error) ExtractSection(string pathInput, string headingQuery, string? titleInput)
    {
        var (full, text, error) = ReadForEdit(pathInput);
        if (error is not null || full is null || text is null) return (null, error);

        var (heading, problem) = FindHeading(ExtractHeadings(SplitLines(text)), headingQuery);
        if (heading is null) return (null, problem);

        var start = LineSpans(text)[heading.Line - 1].Start;
        if (NoteLinks.SectionAt(text, start) is not { } section || section.Start != start)
            return (null, $"'{heading.Title}' 구역의 범위를 알 수 없어 옮기지 않았습니다.");

        // 제목을 따로 주지 않았으면 제목의 /는 하위 폴더가 아니라 글자다.
        var typed = string.IsNullOrWhiteSpace(titleInput) ? section.Title.Replace('/', ' ').Replace('\\', ' ') : titleInput;
        if (BuildNewNotePath(Path.GetDirectoryName(full)!, typed) is not { } note)
            return (null, "새 노트의 이름으로 쓸 수 있는 글자가 없습니다. title을 지정하세요.");
        if (File.Exists(note.Path) || Directory.Exists(note.Path))
            return (null, $"같은 이름의 노트가 있어 옮기지 않았습니다: {ToRelative(note.Path)}. 다른 title을 지정하세요.");

        var newline = text.Contains("\r\n") ? "\r\n" : "\n";
        var extracted = NoteLinks.Extract(text, section, full, note.Path, note.Title, newline);
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(note.Path)!);
            using var stream = new FileStream(note.Path, FileMode.CreateNew, FileAccess.Write);
            stream.Write(Utf8NoBom.GetBytes(extracted.NoteText));
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            return (null, $"새 노트를 만들 수 없어 옮기지 않았습니다: {ex.Message}");
        }

        try
        {
            File.WriteAllText(full, text.Remove(extracted.Start, extracted.Length).Insert(extracted.Start, extracted.Replacement), Utf8NoBom);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            File.Delete(note.Path);
            return (null, $"원래 노트를 고칠 수 없어 옮기지 않았습니다: {ex.Message}");
        }

        AppBridge.Send(new BridgeRequest("reload_if_clean", Path: note.Path));
        var reloaded = AppBridge.Send(new BridgeRequest("reload_if_clean", Path: full))?.Reloaded ?? false;
        return (new
        {
            path = ToRelative(note.Path),
            title = note.Title,
            source = ToRelative(full),
            link = extracted.Replacement.Trim(),
            reloaded_in_app = reloaded,
        }, null);
    }

    // 글로 항목을 찾는다. 줄 번호는 그 사이 바뀔 수 있어, 같은 글이 여럿일 때 고르는 데만 쓴다.
    public (object? Result, string? Error) SetCheckbox(string pathInput, string item, bool isChecked, int line)
    {
        var wanted = item.Trim();
        if (wanted.Length == 0) return (null, "체크박스의 글(text)을 입력하세요.");

        var (full, text, error) = ReadForEdit(pathInput);
        if (error is not null || full is null || text is null) return (null, error);

        var map = new Outline.Map(text);
        var boxes = new List<(int Line, int Mark, bool Checked, string Text)>();
        for (var i = 0; i < map.Spans.Count; i++)
        {
            if (map.IsCode(i)) continue;
            if (Outline.Checkbox(text[map.Spans[i].Start..map.Spans[i].End]) is { } box)
                boxes.Add((i + 1, map.Spans[i].Start + box.Mark, box.Checked, box.Text));
        }

        var matches = boxes.Where(box => box.Text.Equals(wanted, StringComparison.OrdinalIgnoreCase)).ToList();
        if (matches.Count == 0) matches = boxes.Where(box => box.Text.Contains(wanted, StringComparison.OrdinalIgnoreCase)).ToList();
        if (line > 0) matches = matches.Where(box => box.Line == line).ToList();
        if (matches.Count == 0) return (null, $"'{wanted}' 체크박스를 찾지 못했습니다: {ToRelative(full)}");
        if (matches.Count > 1)
            return (null, $"'{wanted}'에 맞는 체크박스가 여러 개입니다: {string.Join(", ", matches.Select(box => $"L{box.Line} {box.Text}"))}. 글을 정확히 쓰거나 line을 지정하세요.");

        var target = matches[0];
        var changed = target.Checked != isChecked;
        var reloaded = false;
        if (changed)
        {
            File.WriteAllText(full, text.Remove(target.Mark, 1).Insert(target.Mark, isChecked ? "x" : " "), Utf8NoBom);
            reloaded = AppBridge.Send(new BridgeRequest("reload_if_clean", Path: full))?.Reloaded ?? false;
        }
        return (new
        {
            path = ToRelative(full),
            line = target.Line,
            text = target.Text,
            @checked = isChecked,
            changed,
            reloaded_in_app = reloaded,
        }, null);
    }

    // 고칠 노트를 읽는다. 저장하지 않은 편집이 있으면 막는다.
    (string? Full, string? Text, string? Error) ReadForEdit(string pathInput)
    {
        var (full, error) = ResolveNotePath(pathInput);
        if (error is not null || full is null) return (null, null, error);
        if (!File.Exists(full)) return (null, null, $"파일을 찾을 수 없습니다: {ToRelative(full)}");
        if (CheckUnsavedEdits(full) is { } unsaved) return (null, null, unsaved);

        return ReadUtf8(full) is { } text ? (full, text, null) : (null, null, "UTF-8 텍스트 파일이 아니라 수정할 수 없습니다.");
    }

    // 정확히 같은 제목을 먼저 찾고, 없으면 그 글이 든 제목을 찾는다.
    static (NoteHeading? Heading, string? Error) FindHeading(List<NoteHeading> headings, string query)
    {
        var wanted = query.Trim().TrimStart('#').Trim();
        if (wanted.Length == 0) return (null, "제목(heading)을 입력하세요.");

        var matches = headings.Where(h => h.Title.Equals(wanted, StringComparison.OrdinalIgnoreCase)).ToList();
        if (matches.Count == 0)
            matches = headings.Where(h => h.Title.Contains(wanted, StringComparison.OrdinalIgnoreCase)).ToList();

        if (matches.Count == 0)
            return (null, $"'{query}' 제목을 찾지 못했습니다. 문서 제목: {string.Join(", ", headings.Select(h => h.Title))}");
        if (matches.Count > 1)
            return (null, $"'{query}'에 맞는 제목이 여러 개입니다: {string.Join(", ", matches.Select(h => $"L{h.Line} {h.Title}"))}. 정확한 제목을 지정하세요.");
        return (matches[0], null);
    }

    static string Shorten(string text) => text.Length > 200 ? text[..200] + "…" : text;
}
