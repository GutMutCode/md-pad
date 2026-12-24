using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using MdPad;

namespace MdPad.Mcp;

sealed record NoteHeading(int Line, int Level, string Title);
sealed record NoteSummary(string Path, long Bytes, string ModifiedAt);
sealed record NoteSearchHit(string Path, int Line, int Column, string Text);
sealed record TemplateInfo(string Name, string RelativePath, string Preview);

// MdPad 노트 폴더·템플릿·세션·복구본·Git 동기화·실행 중 앱 브리지를 다루는 핵심 서비스.
sealed partial class MdPadNotesService
{
    const string DailyFolder = "노트";
    const string TemplatesFolderName = "_templates";
    const int MaxFiles = 20000;
    const long MaxSearchFileSize = 5 * 1024 * 1024;
    static readonly UTF8Encoding Utf8NoBom = new(false);

    static readonly Regex HiddenPattern = new(
        @"^\.(git|hg|svn|sync|export|attach|project|cask|yardoc|sass-cache)$|^(node_modules|vendor)$|\.(pyc|o|elc|lock|css\.map|class)$|~$|^#.*#$",
        RegexOptions.IgnoreCase);

    static readonly Regex HeadingPattern = new(@"^(#{1,6})(?:[ \t]+(.*?))?[ \t]*$");
    static readonly Regex FencePattern = new(@"^ {0,3}(```|~~~)");

    [GeneratedRegex(@"!?\[([^\]\n]*)\]\(\s*<?([^)\s>]*)>?(?:\s+""[^""\n]*"")?\s*\)")]
    private static partial Regex InlineLinkRegex();

    public string DataFolder =>
        Environment.GetEnvironmentVariable("MDPAD_DATA_DIR") is { Length: > 0 } custom
            ? custom
            : Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "MdPad");

    // 앱이 꺼져 있을 때 고친 글을 이만큼 뒤에 올린다.
    static readonly TimeSpan PushDelay = TimeSpan.FromMinutes(1);

    BackgroundSync? _backgroundSync;

    public BackgroundSync Sync => _backgroundSync ??= new BackgroundSync(DataFolder, PushDelay);

    // 노트를 고친 뒤에 부른다. 앱이 켜져 있으면 다시 읽고 올리게 하고, 꺼져 있으면 여기서 올린다. 앱이 다시 읽었으면 true.
    bool NotifyChanged(string path)
    {
        if (AppBridge.Send(new BridgeRequest("reload_if_clean", Path: path)) is { } response) return response.Reloaded;
        Sync.Later(NotesRoot);
        return false;
    }

    public string RecoveryFolder => Path.Combine(DataFolder, "recovery");

    public string NotesRoot
    {
        get
        {
            if (Environment.GetEnvironmentVariable("MDPAD_NOTES_DIR") is { Length: > 0 } custom)
                return Normalize(custom);

            var notesFolderFile = Path.Combine(DataFolder, "notes-folder.txt");
            try
            {
                if (File.Exists(notesFolderFile))
                {
                    var saved = File.ReadAllText(notesFolderFile).Trim();
                    if (saved.Length > 0) return Normalize(saved);
                }
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
            }

            return Normalize(ChooseDefaultNotesFolder());
        }
    }

    public string TemplatesRoot => Path.Combine(NotesRoot, TemplatesFolderName);

    public string TodayNotePath => Path.Combine(NotesRoot, DailyFolder, $"{DateTime.Today:yyyyMMdd}.md");

    static string ChooseDefaultNotesFolder()
    {
        var documents = Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments);
        var home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        string?[] oneDrives =
        [
            Environment.GetEnvironmentVariable("OneDrive"),
            Environment.GetEnvironmentVariable("OneDriveConsumer"),
            Environment.GetEnvironmentVariable("OneDriveCommercial"),
        ];
        var synced = oneDrives.Any(root => !string.IsNullOrEmpty(root) && IsInside(documents, root))
            || documents.Split(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar)
                .Any(part => part.StartsWith("OneDrive", StringComparison.OrdinalIgnoreCase));
        return Path.Combine(documents.Length == 0 || synced ? home : documents, "MdPad");
    }

    public static string Normalize(string path) => Path.TrimEndingDirectorySeparator(Path.GetFullPath(path));

    public static bool SamePath(string a, string b) => string.Equals(a, b, StringComparison.OrdinalIgnoreCase);

    public static bool IsInside(string path, string folder)
    {
        var normPath = Normalize(path);
        var normFolder = Normalize(folder);
        if (SamePath(normPath, normFolder)) return true;
        var prefix = normFolder.EndsWith(Path.DirectorySeparatorChar) ? normFolder : normFolder + Path.DirectorySeparatorChar;
        return normPath.StartsWith(prefix, StringComparison.OrdinalIgnoreCase);
    }

    public string ToRelative(string fullPath) =>
        IsInside(fullPath, NotesRoot)
            ? Path.GetRelativePath(NotesRoot, fullPath).Replace(Path.DirectorySeparatorChar, '/')
            : fullPath;

    // 노트 경로를 확인한다. "today"는 오늘 노트, 상대 경로는 NotesRoot 기준이다. 글 폴더 밖은 차단한다.
    public (string? FullPath, string? Error) ResolveNotePath(string input, bool allowMissingExtension = true)
    {
        var trimmed = (input ?? "").Trim();
        if (trimmed.Length == 0) return (null, "경로가 비어 있습니다.");

        if (trimmed.Equals("today", StringComparison.OrdinalIgnoreCase) || trimmed == "오늘")
            return (TodayNotePath, null);

        string candidate;
        try
        {
            var normalized = trimmed.Replace('/', Path.DirectorySeparatorChar);
            candidate = Path.IsPathRooted(normalized)
                ? Normalize(normalized)
                : Normalize(Path.Combine(NotesRoot, normalized));
        }
        catch (Exception ex) when (ex is ArgumentException or NotSupportedException or PathTooLongException)
        {
            return (null, $"잘못된 경로입니다: {ex.Message}");
        }

        if (!IsInside(candidate, NotesRoot))
            return (null, $"글 폴더({NotesRoot}) 밖의 경로에는 접근할 수 없습니다.");

        if (allowMissingExtension && !File.Exists(candidate) && Path.GetExtension(candidate).Length == 0 && File.Exists(candidate + ".md"))
            candidate += ".md";

        return (candidate, null);
    }

    public object GetWorkspaceStatus()
    {
        var root = NotesRoot;
        var today = TodayNotePath;
        var templates = ListTemplates();
        var recent = ReadRecentFiles().Take(10).Select(ToRelative).ToList();
        var session = Session.Load(Path.Combine(DataFolder, "session.json"));
        var sessionDocs = session?.Documents.Select(d => ToRelative(d.Path)).ToList() ?? [];
        var live = AppBridge.Send(new BridgeRequest("get_active"));
        var gitAvailable = IsGitSyncAvailable(root);

        return new
        {
            notes_folder = root,
            today_note = ToRelative(today),
            today_note_exists = File.Exists(today),
            templates_folder = ToRelative(TemplatesRoot),
            template_count = templates.Count,
            git_sync_available = gitAvailable,
            background_push_pending = Sync.IsPending,
            background_push_error = Sync.LastError,
            app_running = live?.Ok == true,
            active_document = live?.Ok == true
                ? new
                {
                    path = live.Path is { } p ? ToRelative(p) : null,
                    name = live.Name,
                    is_dirty = live.IsDirty,
                    is_image = live.IsImage,
                    is_narrowed = live.IsNarrowed,
                    caret_offset = live.CaretOffset,
                    selection_length = live.SelectionLength,
                }
                : null,
            recent_files = recent,
            session_documents = sessionDocs,
        };
    }

    public List<NoteSummary> ListNotes(string? subfolder, string? query, int limit)
    {
        var root = NotesRoot;
        var scanRoot = root;
        if (!string.IsNullOrWhiteSpace(subfolder))
        {
            var resolved = ResolveNotePath(subfolder, allowMissingExtension: false);
            if (resolved.Error is not null || resolved.FullPath is null) return [];
            scanRoot = resolved.FullPath;
        }
        if (!Directory.Exists(scanRoot)) return [];

        var files = EnumerateMarkdownFiles(scanRoot);
        var entries = files.Select(full =>
        {
            var info = new FileInfo(full);
            return new NoteSummary(ToRelative(full), info.Length, info.LastWriteTime.ToString("yyyy-MM-dd HH:mm", CultureInfo.InvariantCulture));
        });

        if (!string.IsNullOrWhiteSpace(query))
        {
            entries = entries
                .Select(entry => (entry, score: FuzzyScore(entry.Path, query)))
                .Where(pair => pair.score >= 0)
                .OrderByDescending(pair => pair.score)
                .ThenBy(pair => pair.entry.Path.Length)
                .Select(pair => pair.entry);
        }

        return entries.Take(Math.Clamp(limit, 1, 500)).ToList();
    }

    public List<NoteSearchHit> SearchNotes(string query, string? subfolder, int limit)
    {
        var hits = new List<NoteSearchHit>();
        if (string.IsNullOrEmpty(query)) return hits;

        var scanRoot = NotesRoot;
        if (!string.IsNullOrWhiteSpace(subfolder))
        {
            var resolved = ResolveNotePath(subfolder, allowMissingExtension: false);
            if (resolved.Error is not null || resolved.FullPath is null) return hits;
            scanRoot = resolved.FullPath;
        }
        if (!Directory.Exists(scanRoot)) return hits;

        var maxHits = Math.Clamp(limit, 1, 200);
        foreach (var file in EnumerateMarkdownFiles(scanRoot))
        {
            string? text;
            try
            {
                if (new FileInfo(file).Length > MaxSearchFileSize) continue;
                text = ReadUtf8(file);
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
                continue;
            }
            if (text is null) continue;

            var found = FindAllOccurrences(text, query);
            if (found.Count == 0) continue;

            var spans = LineSpans(text);
            var line = 0;
            var rel = ToRelative(file);
            foreach (var index in found)
            {
                while (line + 1 < spans.Count && spans[line + 1].Start <= index) line++;
                var snippet = text[spans[line].Start..spans[line].End].Trim();
                if (snippet.Length > 200) snippet = snippet[..200] + "…";
                hits.Add(new NoteSearchHit(rel, line + 1, index - spans[line].Start + 1, snippet));
                if (hits.Count >= maxHits) return hits;
            }
        }
        return hits;
    }

    public (object? Result, string? Error) ReadNote(string pathInput, bool includeOutline)
    {
        var (full, error) = ResolveNotePath(pathInput);
        if (error is not null || full is null) return (null, error);
        if (!File.Exists(full)) return (null, $"파일을 찾을 수 없습니다: {ToRelative(full)}");

        var text = ReadUtf8(full);
        if (text is null) return (null, "UTF-8 텍스트 파일이 아니라 읽을 수 없습니다.");

        var newline = text.Contains("\r\n") ? "\r\n" : "\n";
        var lines = SplitLines(text);
        var headings = includeOutline ? ExtractHeadings(lines) : null;
        var links = includeOutline ? ExtractLinks(text) : null;
        var unsavedReason = CheckUnsavedEdits(full);

        return (new
        {
            path = ToRelative(full),
            full_path = full,
            newline = newline == "\r\n" ? "CRLF" : "LF",
            line_count = lines.Count,
            has_unsaved_edits = unsavedReason is not null,
            unsaved_warning = unsavedReason,
            headings,
            links,
            content = text,
        }, null);
    }

    public List<TemplateInfo> ListTemplates()
    {
        var root = TemplatesRoot;
        if (!Directory.Exists(root)) return [];

        var list = new List<TemplateInfo>();
        foreach (var file in EnumerateMarkdownFiles(root))
        {
            var text = ReadUtf8(file);
            if (text is null) continue;

            var relative = Path.GetRelativePath(root, file).Replace(Path.DirectorySeparatorChar, '/');
            var name = relative.EndsWith(".md", StringComparison.OrdinalIgnoreCase) ? relative[..^3] : relative;
            var preview = text.Replace("\r\n", "\n").Split('\n').FirstOrDefault(l => l.Trim().Length > 0)?.Trim() ?? "";
            if (preview.Length > 80) preview = preview[..80] + "…";
            list.Add(new TemplateInfo(name, relative, preview));
        }
        list.Sort((a, b) => StringComparer.CurrentCultureIgnoreCase.Compare(a.Name, b.Name));
        return list;
    }

    public (string? Name, string? Rendered, string? Error) RenderTemplate(string nameInput, string newline = "\n")
    {
        var query = (nameInput ?? "").Trim();
        if (query.Length == 0) return (null, null, "템플릿 이름을 입력하세요.");

        var templates = ListTemplates();
        if (templates.Count == 0) return (null, null, $"템플릿이 없습니다. {TemplatesRoot} 폴더에 .md 파일을 추가하세요.");

        var normalizedQuery = query.Replace('\\', '/');
        if (normalizedQuery.EndsWith(".md", StringComparison.OrdinalIgnoreCase))
            normalizedQuery = normalizedQuery[..^3];

        var match = templates.FirstOrDefault(t => t.Name.Equals(normalizedQuery, StringComparison.OrdinalIgnoreCase))
            ?? templates
                .Select(t => (t, score: FuzzyScore(t.Name, normalizedQuery)))
                .Where(pair => pair.score >= 0)
                .OrderByDescending(pair => pair.score)
                .ThenBy(pair => pair.t.Name.Length)
                .Select(pair => pair.t)
                .FirstOrDefault();

        if (match is null)
            return (null, null, $"'{nameInput}'에 맞는 템플릿을 찾지 못했습니다. 사용 가능: {string.Join(", ", templates.Select(t => t.Name))}");

        var full = Path.Combine(TemplatesRoot, match.RelativePath.Replace('/', Path.DirectorySeparatorChar));
        var raw = ReadUtf8(full);
        if (raw is null) return (null, null, $"템플릿을 읽을 수 없습니다: {match.RelativePath}");

        var rendered = RenderVariables(raw, DateTime.Now, newline);
        return (match.Name, rendered, null);
    }

    public static string RenderVariables(string content, DateTime now, string newline = "\n")
    {
        var normalized = content.Replace("\r\n", "\n").Replace("\r", "\n");
        var rendered = normalized
            .Replace("{{date}}", now.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture))
            .Replace("{{time}}", now.ToString("HH:mm", CultureInfo.InvariantCulture))
            .Replace("{{datetime}}", now.ToString("yyyy-MM-dd HH:mm", CultureInfo.InvariantCulture));
        return newline == "\n" ? rendered : rendered.Replace("\n", newline);
    }

    public (object? Result, string? Error) CreateNote(string titleInput, string? content, string? templateName, bool openInApp)
    {
        var parsed = BuildNewNotePath(NotesRoot, titleInput);
        if (parsed is null) return (null, "유효한 노트 제목을 입력하세요.");

        var (fullPath, title) = parsed.Value;
        if (File.Exists(fullPath))
            return (null, $"이미 같은 이름의 노트가 있습니다: {ToRelative(fullPath)}");

        string body;
        if (!string.IsNullOrWhiteSpace(templateName))
        {
            var (_, rendered, err) = RenderTemplate(templateName, "\n");
            if (err is not null || rendered is null) return (null, err);
            body = string.IsNullOrWhiteSpace(content)
                ? $"# {title}\n\n{rendered}\n"
                : $"# {title}\n\n{rendered}\n\n{content.Replace("\r\n", "\n")}\n";
        }
        else if (!string.IsNullOrWhiteSpace(content))
        {
            var normalized = content.Replace("\r\n", "\n");
            body = normalized.TrimStart().StartsWith("# ") ? normalized : $"# {title}\n\n{normalized}";
            if (!body.EndsWith('\n')) body += "\n";
        }
        else
        {
            body = $"# {title}\n\n";
        }

        Directory.CreateDirectory(Path.GetDirectoryName(fullPath)!);
        File.WriteAllText(fullPath, body, Utf8NoBom);

        NotifyChanged(fullPath);
        var opened = openInApp && AppBridge.Send(new BridgeRequest("open", Path: fullPath))?.Ok == true;

        return (new
        {
            path = ToRelative(fullPath),
            full_path = fullPath,
            title,
            opened_in_app = opened,
        }, null);
    }

    public (object? Result, string? Error) AppendNote(string pathInput, string? content, string? templateName, bool withDivider)
    {
        var (full, error) = ResolveNotePath(pathInput, allowMissingExtension: false);
        if (error is not null || full is null) return (null, error);
        if (Path.GetExtension(full).Length == 0) full += ".md";

        if (CheckUnsavedEdits(full) is { } unsaved)
            return (null, unsaved);

        var existing = File.Exists(full) ? ReadUtf8(full) : "";
        if (existing is null) return (null, "UTF-8 텍스트 파일이 아니라 수정할 수 없습니다.");

        var newline = existing.Contains("\r\n") ? "\r\n" : "\n";
        var parts = new List<string>();
        if (!string.IsNullOrWhiteSpace(templateName))
        {
            var (_, rendered, err) = RenderTemplate(templateName, newline);
            if (err is not null || rendered is null) return (null, err);
            parts.Add(rendered);
        }
        if (!string.IsNullOrWhiteSpace(content))
        {
            var normalized = content.Replace("\r\n", "\n").Replace("\r", "\n");
            if (newline != "\n") normalized = normalized.Replace("\n", newline);
            parts.Add(normalized);
        }
        if (parts.Count == 0) return (null, "추가할 content 또는 template을 지정하세요.");

        var block = string.Join(newline + newline, parts);
        string updated;
        var trimmedEnd = existing.Length;
        while (trimmedEnd > 0 && existing[trimmedEnd - 1] is '\r' or '\n') trimmedEnd--;
        if (existing[..trimmedEnd].Trim().Length == 0)
        {
            updated = block + newline;
        }
        else
        {
            var separator = withDivider ? $"{newline}{newline}---{newline}{newline}" : $"{newline}{newline}";
            updated = existing[..trimmedEnd] + separator + block + newline;
        }

        Directory.CreateDirectory(Path.GetDirectoryName(full)!);
        File.WriteAllText(full, updated, Utf8NoBom);
        var reloaded = NotifyChanged(full);

        return (new
        {
            path = ToRelative(full),
            appended_length = block.Length,
            reloaded_in_app = reloaded,
        }, null);
    }

    public (object? Result, string? Error) UpdateSection(string pathInput, string headingQuery, string newBody, bool replaceHeading)
    {
        var (full, error) = ResolveNotePath(pathInput);
        if (error is not null || full is null) return (null, error);
        if (!File.Exists(full)) return (null, $"파일을 찾을 수 없습니다: {ToRelative(full)}");

        if (CheckUnsavedEdits(full) is { } unsaved)
            return (null, unsaved);

        var text = ReadUtf8(full);
        if (text is null) return (null, "UTF-8 텍스트 파일이 아니라 수정할 수 없습니다.");

        var newline = text.Contains("\r\n") ? "\r\n" : "\n";
        var lines = SplitLines(text);
        var headings = ExtractHeadings(lines);
        var (target, problem) = FindHeading(headings, headingQuery);
        if (target is null) return (null, problem);

        var startLine = target.Line - 1; // 0-based
        var endLine = lines.Count;
        foreach (var h in headings)
        {
            if (h.Line > target.Line && h.Level <= target.Level)
            {
                endLine = h.Line - 1;
                break;
            }
        }

        // 다음 제목 앞의 빈 줄은 유지한다.
        var trailingBlanks = 0;
        if (endLine < lines.Count)
        {
            while (endLine - trailingBlanks > startLine + 1 && string.IsNullOrWhiteSpace(lines[endLine - trailingBlanks - 1]))
                trailingBlanks++;
        }

        var bodyLines = SplitLines(newBody.Replace("\r\n", "\n").Replace("\r", "\n"));
        var replacement = new List<string>();
        if (!replaceHeading) replacement.Add(lines[startLine]);
        replacement.AddRange(bodyLines);
        for (var i = 0; i < trailingBlanks; i++) replacement.Add("");

        var updatedLines = new List<string>(lines.Count);
        updatedLines.AddRange(lines.Take(startLine));
        updatedLines.AddRange(replacement);
        updatedLines.AddRange(lines.Skip(endLine));

        var updatedText = string.Join(newline, updatedLines);
        File.WriteAllText(full, updatedText, Utf8NoBom);
        var reloaded = NotifyChanged(full);

        return (new
        {
            path = ToRelative(full),
            heading = target.Title,
            line = target.Line,
            reloaded_in_app = reloaded,
        }, null);
    }

    public object GetActiveEditor()
    {
        var resp = AppBridge.Send(new BridgeRequest("get_active"));
        if (resp is null || !resp.Ok)
        {
            return new
            {
                app_running = false,
                message = "실행 중인 MdPad 창에 연결하지 못했습니다. 파일 기반 도구(read_note, append_note 등)는 앱 없이도 사용할 수 있습니다.",
            };
        }

        return new
        {
            app_running = true,
            path = resp.Path is { } p ? ToRelative(p) : null,
            full_path = resp.Path,
            name = resp.Name,
            is_dirty = resp.IsDirty,
            is_image = resp.IsImage,
            is_narrowed = resp.IsNarrowed,
            newline = resp.Newline == "\r\n" ? "CRLF" : "LF",
            caret_offset = resp.CaretOffset,
            selection_start = resp.SelectionStart,
            selection_length = resp.SelectionLength,
            selected_text = resp.SelectedText,
            visible_first_line = resp.VisibleFirstLine,
            visible_last_line = resp.VisibleLastLine,
            text_length = resp.TextLength,
            content = resp.Content,
            open_documents = resp.OpenDocuments?.Select(d => new
            {
                path = d.Path is { } dp ? ToRelative(dp) : null,
                name = d.Name,
                is_dirty = d.IsDirty,
                is_current = d.IsCurrent,
            }),
        };
    }

    public (object? Result, string? Error) InsertInEditor(string? text, string? templateName, string mode)
    {
        var active = AppBridge.Send(new BridgeRequest("get_active"));
        if (active is null || !active.Ok)
            return (null, "실행 중인 MdPad 창을 찾지 못했습니다. MdPad를 연 뒤 다시 시도하거나 파일 도구(append_note)를 사용하세요.");

        var newline = active.Newline ?? "\n";
        var parts = new List<string>();
        if (!string.IsNullOrWhiteSpace(templateName))
        {
            var (_, rendered, err) = RenderTemplate(templateName, newline);
            if (err is not null || rendered is null) return (null, err);
            parts.Add(rendered);
        }
        if (!string.IsNullOrEmpty(text))
        {
            parts.Add(text);
        }
        if (parts.Count == 0) return (null, "삽입할 text 또는 template을 입력하세요.");

        var combined = string.Join(newline + newline, parts);
        var resp = AppBridge.Send(new BridgeRequest("insert", Text: combined, Mode: mode), timeoutMs: 2000);
        if (resp is null || !resp.Ok)
            return (null, resp?.Error ?? "편집기에 삽입하지 못했습니다.");

        return (new
        {
            ok = true,
            path = resp.Path is { } p ? ToRelative(p) : null,
            name = resp.Name,
            mode = resp.Mode,
            caret_offset = resp.CaretOffset,
            text_length = resp.TextLength,
            message = resp.Message,
        }, null);
    }

    public (object? Result, string? Error) OpenNoteInApp(string pathInput, bool splitPane, string? heading = null)
    {
        var (full, error) = ResolveNotePath(pathInput);
        if (error is not null || full is null) return (null, error);

        var resp = AppBridge.Send(new BridgeRequest("open", Path: full, SplitPane: splitPane, Heading: heading), timeoutMs: 2000);
        if (resp is null || !resp.Ok)
            return (null, resp?.Error ?? "실행 중인 MdPad 창에서 열지 못했습니다. MdPad가 실행 중인지 확인하세요.");

        return (new
        {
            ok = true,
            path = ToRelative(full),
            split_pane = splitPane,
            message = resp.Message,
        }, null);
    }

    // 오른쪽 칸에 띄운 초안을 닫는다. 사용자가 초안을 고쳤으면 discardChanges 없이는 앱이 거절한다.
    public (object? Result, string? Error) CloseDraft(bool discardChanges)
    {
        var resp = AppBridge.Send(new BridgeRequest("close_draft", Force: discardChanges), timeoutMs: 2000);
        if (resp is null || !resp.Ok)
            return (null, resp?.Error ?? "실행 중인 MdPad 창을 찾지 못했습니다.");

        return (new
        {
            ok = true,
            message = resp.Message,
        }, null);
    }

    public (object? Result, string? Error) SyncNotes()
    {
        var root = NotesRoot;
        if (!IsGitSyncAvailable(root))
            return (null, $"글 폴더({root})에 origin 원격 저장소가 연결된 Git 저장소가 없습니다.");

        var add = RunGit(root, "add", "-A");
        if (!add.Ok) return (null, $"git add 실패: {FirstLine(add.Output)}");

        var staged = RunGit(root, "diff", "--cached", "--name-only", "-z");
        if (!staged.Ok) return (null, $"git diff 실패: {FirstLine(staged.Output)}");

        var files = staged.Output.Split('\0', StringSplitOptions.RemoveEmptyEntries).ToList();
        if (files.Count > 0)
        {
            var names = files.Select(Path.GetFileNameWithoutExtension).Distinct().ToList();
            var shown = string.Join(", ", names.Take(3)) + (names.Count > 3 ? $" 외 {names.Count - 3}개" : "");
            var message = $"MdPad 자동 저장: {shown} ({Environment.MachineName})";
            var commit = RunGit(root, "commit", "-q", "-m", message);
            if (!commit.Ok) return (null, $"git commit 실패: {FirstLine(commit.Output)}");
        }

        var pull = RunGit(root, "pull", "-q", "--rebase", "--autostash");
        if (!pull.Ok)
        {
            if (Directory.Exists(Path.Combine(root, ".git", "rebase-merge")) || Directory.Exists(Path.Combine(root, ".git", "rebase-apply")))
            {
                RunGit(root, "rebase", "--abort");
                return (null, "원격 저장소와 충돌이 발생해 rebase를 중단했습니다. 글 폴더에서 직접 병합해 주세요.");
            }
            return (null, $"git pull 실패: {FirstLine(pull.Output)}");
        }

        var ahead = RunGit(root, "rev-list", "--count", "@{upstream}..HEAD");
        if (files.Count > 0 || !ahead.Ok || ahead.Output.Trim() != "0")
        {
            var push = RunGit(root, "push", "-q", "origin", "HEAD");
            if (!push.Ok) return (null, $"git push 실패: {FirstLine(push.Output)}");
        }

        // 받아 온 글로 바뀐 파일을 앱이 다시 읽도록 알린다. 고치는 중인 문서는 앱이 그대로 둔다.
        _ = AppBridge.Send(new BridgeRequest("reload_if_clean"));

        return (new
        {
            ok = true,
            committed_files = files,
            message = files.Count > 0 ? $"글 {files.Count}개를 커밋하고 원격 저장소에 올렸습니다." : "Git 원격 저장소와 동기화했습니다.",
        }, null);
    }

    // 실행 중인 MdPad 미저장 상태 또는 RecoveryStore 복사본 존재 여부를 검사한다.
    public string? CheckUnsavedEdits(string fullPath)
    {
        var live = AppBridge.Send(new BridgeRequest("check_dirty", Path: fullPath));
        if (live is { Ok: true, IsDirty: true })
        {
            return $"'{ToRelative(fullPath)}'은(는) 지금 MdPad에서 저장하지 않은 채 편집 중입니다. 덮어쓰지 않았습니다. 실행 중인 편집기에 직접 반영하려면 insert_in_editor를 사용하거나 먼저 저장하세요.";
        }

        if (!Directory.Exists(RecoveryFolder)) return null;
        try
        {
            foreach (var infoPath in Directory.GetFiles(RecoveryFolder, "*.json"))
            {
                var id = Path.GetFileNameWithoutExtension(infoPath);
                var textPath = Path.Combine(RecoveryFolder, id + ".md");
                if (!File.Exists(textPath)) continue;

                var json = File.ReadAllText(infoPath);
                using var doc = JsonDocument.Parse(json);
                if (!doc.RootElement.TryGetProperty("Path", out var pathProp) || pathProp.ValueKind != JsonValueKind.String)
                    continue;

                var recPath = pathProp.GetString();
                if (recPath is not null && SamePath(Normalize(recPath), Normalize(fullPath)))
                {
                    return $"'{ToRelative(fullPath)}'에 저장되지 않은 자동 복구본이 남아 있어 덮어쓰지 않았습니다. MdPad에서 먼저 확인·저장해 주세요.";
                }
            }
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or JsonException)
        {
        }
        return null;
    }

    static (string Path, string Title)? BuildNewNotePath(string folder, string typed)
    {
        var parts = typed.Replace('\\', '/').Split('/').Select(part => part.Trim()).Where(part => part.Length > 0).ToList();
        if (parts.Count == 0) return null;

        var title = parts[^1];
        if (title.EndsWith(".md", StringComparison.OrdinalIgnoreCase)) title = title[..^3].Trim();
        var name = SanitizeFileName(string.Join('_', title.Split(' ', StringSplitOptions.RemoveEmptyEntries)));
        if (name.Length == 0) return null;

        var folders = parts.SkipLast(1).Select(SanitizeFileName).Where(part => part.Length > 0 && part != "..");
        return (Path.Combine([folder, .. folders, name + ".md"]), title);
    }

    static string SanitizeFileName(string text) =>
        new string(text.Where(c => !Path.GetInvalidFileNameChars().Contains(c)).ToArray()).Trim().Trim('.');

    List<string> EnumerateMarkdownFiles(string root)
    {
        var files = new List<string>();
        var pending = new Stack<string>();
        pending.Push(root);
        while (pending.Count > 0 && files.Count < MaxFiles)
        {
            var folder = pending.Pop();
            try
            {
                foreach (var entry in new DirectoryInfo(folder).EnumerateFileSystemInfos())
                {
                    if (HiddenPattern.IsMatch(entry.Name) || (entry.Attributes & (FileAttributes.Hidden | FileAttributes.System)) != 0)
                        continue;

                    if (entry is DirectoryInfo) pending.Push(entry.FullName);
                    else if (entry.Extension.Equals(".md", StringComparison.OrdinalIgnoreCase)) files.Add(entry.FullName);
                }
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
            }
        }
        files.Sort(StringComparer.CurrentCultureIgnoreCase);
        return files;
    }

    List<string> ReadRecentFiles()
    {
        var file = Path.Combine(DataFolder, "recent-files.txt");
        try
        {
            if (!File.Exists(file)) return [];
            return File.ReadAllLines(file).Where(line => line.Length > 0 && File.Exists(line)).ToList();
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            return [];
        }
    }

    static string? ReadUtf8(string path)
    {
        try
        {
            using var reader = new StreamReader(path, new UTF8Encoding(false, throwOnInvalidBytes: true), detectEncodingFromByteOrderMarks: true);
            var text = reader.ReadToEnd();
            return text.Contains('\0') ? null : text;
        }
        catch (Exception ex) when (ex is DecoderFallbackException or IOException or UnauthorizedAccessException)
        {
            return null;
        }
    }

    static List<string> SplitLines(string text) =>
        text.Replace("\r\n", "\n").Split('\n').ToList();

    static List<(int Start, int End)> LineSpans(string text)
    {
        var spans = new List<(int Start, int End)>();
        var start = 0;
        for (var i = 0; i < text.Length; i++)
        {
            if (text[i] != '\n') continue;
            var end = i > start && text[i - 1] == '\r' ? i - 1 : i;
            spans.Add((start, end));
            start = i + 1;
        }
        spans.Add((start, text.Length));
        return spans;
    }

    static List<NoteHeading> ExtractHeadings(List<string> lines)
    {
        var headings = new List<NoteHeading>();
        string? fence = null;
        for (var i = 0; i < lines.Count; i++)
        {
            var line = lines[i];
            var fenceMatch = FencePattern.Match(line);
            if (fenceMatch.Success)
            {
                var marker = fenceMatch.Groups[1].Value;
                if (fence is null) fence = marker;
                else if (marker[0] == fence[0]) fence = null;
                continue;
            }
            if (fence is not null) continue;

            var match = HeadingPattern.Match(line);
            if (!match.Success) continue;
            var level = match.Groups[1].Value.Length;
            var title = match.Groups[2].Value.Trim().TrimEnd('#').Trim();
            headings.Add(new NoteHeading(i + 1, level, title));
        }
        return headings;
    }

    static List<object> ExtractLinks(string text)
    {
        var links = new List<object>();
        foreach (Match match in InlineLinkRegex().Matches(text))
        {
            links.Add(new { label = match.Groups[1].Value, target = match.Groups[2].Value });
        }
        return links;
    }

    static bool IsGitSyncAvailable(string folder)
    {
        if (!Directory.Exists(Path.Combine(folder, ".git"))) return false;
        var remote = RunGit(folder, "remote", "get-url", "origin");
        return remote.Ok && remote.Output.Trim().Length > 0;
    }

    static (bool Ok, string Output) RunGit(string folder, params string[] args)
    {
        try
        {
            var start = new ProcessStartInfo("git")
            {
                WorkingDirectory = folder,
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                StandardOutputEncoding = Encoding.UTF8,
                StandardErrorEncoding = Encoding.UTF8,
            };
            start.Environment["GIT_TERMINAL_PROMPT"] = "0";
            start.ArgumentList.Add("-c");
            start.ArgumentList.Add("core.quotepath=false");
            foreach (var arg in args) start.ArgumentList.Add(arg);

            using var process = Process.Start(start)!;
            var stdout = process.StandardOutput.ReadToEndAsync();
            var stderr = process.StandardError.ReadToEndAsync();
            if (!process.WaitForExit(60_000))
            {
                process.Kill(entireProcessTree: true);
                return (false, "git이 60초 안에 끝나지 않았습니다.");
            }
            return (process.ExitCode == 0, stdout.Result + stderr.Result);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or System.ComponentModel.Win32Exception)
        {
            return (false, ex.Message);
        }
    }

    static string FirstLine(string text) => text.Trim().Split('\n').FirstOrDefault()?.Trim() ?? "";

    static List<int> FindAllOccurrences(string text, string query)
    {
        var results = new List<int>();
        if (query.Length == 0) return results;
        var comparison = query.Any(char.IsUpper) ? StringComparison.Ordinal : StringComparison.OrdinalIgnoreCase;
        var index = 0;
        while ((index = text.IndexOf(query, index, comparison)) >= 0)
        {
            results.Add(index);
            index += query.Length;
        }
        return results;
    }

    // 한글 초성과 부분 일치까지 지원하는 퍼지 점수 (Finder.cs의 FuzzyMatch와 같은 규칙).
    const string KoreanInitials = "ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ";

    public static int FuzzyScore(string text, string query)
    {
        var total = 0;
        foreach (var part in query.Split(' ', StringSplitOptions.RemoveEmptyEntries))
        {
            var score = FuzzyScorePart(text, part);
            if (score < 0) return -1;
            total += score;
        }
        return total;
    }

    static int FuzzyScorePart(string text, string part)
    {
        var index = text.IndexOf(part, StringComparison.OrdinalIgnoreCase);
        if (index >= 0)
        {
            var atWordStart = index == 0 || !char.IsLetterOrDigit(text[index - 1]);
            return 2000 - Math.Min(index, 500) + (atWordStart ? 500 : 0);
        }

        var pos = 0;
        var gaps = 0;
        foreach (var c in part)
        {
            var found = pos;
            while (found < text.Length && !FuzzyCharMatches(text[found], c)) found++;
            if (found >= text.Length) return -1;
            gaps += found - pos;
            pos = found + 1;
        }
        return Math.Max(1, 1000 - gaps);
    }

    static bool FuzzyCharMatches(char textChar, char queryChar)
    {
        if (char.ToUpperInvariant(textChar) == char.ToUpperInvariant(queryChar)) return true;
        if (textChar is < '가' or > '힣') return false;

        var initial = KoreanInitials.IndexOf(queryChar);
        if (initial >= 0) return (textChar - '가') / 588 == initial;
        if (queryChar is < '가' or > '힣') return false;
        return (queryChar - '가') % 28 == 0 && (textChar - '가') / 28 == (queryChar - '가') / 28;
    }
}
