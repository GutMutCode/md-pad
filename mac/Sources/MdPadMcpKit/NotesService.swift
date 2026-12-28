import Foundation
import MdPadCore

// 도구가 하지 못한 일과 그 이유. MCP 응답의 isError로 나간다.
public struct ToolError: Error {
    public let message: String

    public init(_ message: String) {
        self.message = message
    }
}

// MdPad의 글 폴더·템플릿·세션·복구본·Git 동기화와 실행 중인 앱을 다루는 MCP 도구의 본체.
// Windows의 mcp/MdPadNotesService.cs와 같은 도구를 같은 이름의 결과로 돌려준다.
public final class NotesService {
    static let maxSnippetLength = 200
    static let maxSearchedFileSize = 5 * 1024 * 1024
    static let linkPattern = try! NSRegularExpression(pattern: #"!?\[([^\]\n]*)\]\(\s*<?([^)\s>]*)>?(?:\s+"[^"\n]*")?\s*\)"#)

    let dataFolder: URL
    let socketPath: String
    let fixedNotesRoot: String?
    let now: () -> Date
    public let backgroundSync: BackgroundSync

    // 확인 프로그램은 폴더와 소켓, 시각을 정해서 만든다.
    public init(dataFolder: URL = AppBridge.dataFolder, notesRoot: String? = nil, socketPath: String? = nil, pushDelay: TimeInterval = 60, isSyncEnabled: (() -> Bool)? = nil, now: @escaping () -> Date = Date.init) {
        self.dataFolder = dataFolder
        self.fixedNotesRoot = notesRoot
        let resolvedSocket = socketPath ?? AppBridge.socketPath(in: dataFolder)
        self.socketPath = resolvedSocket
        self.now = now
        self.backgroundSync = BackgroundSync(dataFolder: dataFolder, socketPath: resolvedSocket, delay: pushDelay, isSyncEnabled: isSyncEnabled)
    }

    // 노트를 고친 뒤에 부른다. 앱이 켜져 있으면 다시 읽고 올리게 하고, 꺼져 있으면 여기서 올린다. 앱이 다시 읽었으면 true.
    @discardableResult
    func notifyChanged(_ path: String) -> Bool {
        if let response = send(BridgeRequest("reload_if_clean", path: path)) { return response.reloaded ?? false }
        backgroundSync.later(notesRoot)
        return false
    }

    // 앱이 쓰는 글 폴더. 사용자가 설정에서 고른 폴더는 앱의 설정에서 읽는다. 앱에서 바꾸면 다음 요청부터 따라간다.
    public var notesRoot: String {
        if let fixedNotesRoot { return FileTreeModel.normalize(fixedNotesRoot) }
        // 앱 안에 들어 있는 MCP 서버는 앱과 번들 ID가 같아서 기본 설정이 곧 앱의 설정이다.
        let settings = Bundle.main.bundleIdentifier == NotesFolder.appID ? UserDefaults.standard : UserDefaults(suiteName: NotesFolder.appID)
        NotesFolder.chosen = settings?.string(forKey: NotesFolder.settingsKey)
        return FileTreeModel.normalize(NotesFolder.current.path)
    }

    var templatesRoot: String { Templates.folder(notesRoot) }
    var todayNote: String { NotesFolder.dailyNote(notesRoot, now()) }
    var recoveryFolder: URL { dataFolder.appendingPathComponent("recovery") }

    func send(_ request: BridgeRequest, timeout: TimeInterval = 0.8) -> BridgeResponse? {
        AppBridge.send(request, timeout: timeout, socketPath: socketPath)
    }

    // MARK: 경로

    // 글 폴더 기준의 경로. 글 폴더 밖이면 전체 경로 그대로다. 한글 자모가 풀린 이름(NFD)은 합쳐서 보여 준다.
    public func relative(_ fullPath: String) -> String {
        let root = notesRoot
        let path = FileTreeModel.normalize(fullPath)
        if FileTree.samePath(path, root) { return "." }
        return (FileTree.isInside(path, root) ? String(path.dropFirst(root.count + 1)) : path).precomposedStringWithCanonicalMapping
    }

    // "today"는 오늘 노트, 상대 경로는 글 폴더 기준이다. 글 폴더 밖은 막는다.
    public func resolve(_ input: String, allowMissingExtension: Bool = true) throws -> String {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { throw ToolError("경로가 비어 있습니다.") }
        if trimmed.lowercased() == "today" || trimmed == "오늘" { return todayNote }

        let root = notesRoot
        let expanded = (trimmed as NSString).expandingTildeInPath
        var candidate = FileTreeModel.normalize(expanded.hasPrefix("/") ? expanded : (root as NSString).appendingPathComponent(expanded))
        if !FileTree.isInside(candidate, root) { throw ToolError("글 폴더(\(root)) 밖의 경로에는 접근할 수 없습니다.") }

        let files = FileManager.default
        if allowMissingExtension, !files.fileExists(atPath: candidate), (candidate as NSString).pathExtension.isEmpty, files.fileExists(atPath: candidate + ".md") {
            candidate += ".md"
        }
        return candidate
    }

    func markdownFiles(_ root: String) -> [URL] {
        ((try? ProjectFiles.list(URL(fileURLWithPath: root, isDirectory: true))) ?? []).filter { $0.pathExtension.lowercased() == "md" }
    }

    func scanRoot(_ subfolder: String?) -> String? {
        var root = notesRoot
        if let subfolder, !subfolder.trimmingCharacters(in: .whitespaces).isEmpty {
            guard let resolved = try? resolve(subfolder, allowMissingExtension: false) else { return nil }
            root = resolved
        }
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: root, isDirectory: &isFolder) && isFolder.boolValue ? root : nil
    }

    // MARK: 조회

    public func workspaceStatus() -> JSON {
        let today = todayNote
        let recent = RecentFiles(dataFolder.appendingPathComponent("recent-files.txt")).existing().prefix(10).map { JSON.string(relative($0)) }
        let session = Session.load(dataFolder.appendingPathComponent("session.json"))?.documents.map { JSON.string(relative($0.path)) } ?? []
        let live = send(BridgeRequest("get_active"))
        let running = live?.ok == true

        return [
            "notes_folder": .string(notesRoot),
            "today_note": .string(relative(today)),
            "today_note_exists": .bool(FileManager.default.fileExists(atPath: today)),
            "templates_folder": .string(relative(templatesRoot)),
            "template_count": .int(Templates.list(notesRoot).count),
            "git_sync_available": .bool(GitSync.at(notesRoot) != nil),
            "background_push_pending": .bool(backgroundSync.isPending),
            "background_push_error": JSON(backgroundSync.lastError),
            "app_running": .bool(running),
            "active_document": running ? [
                "path": JSON(live?.path.map(relative)),
                "name": JSON(live?.name),
                "is_dirty": .bool(live?.isDirty ?? false),
                "is_image": .bool(live?.isImage ?? false),
                "is_narrowed": .bool(live?.isNarrowed ?? false),
                "caret_offset": .int(live?.caretOffset ?? 0),
                "selection_length": .int(live?.selectionLength ?? 0),
            ] : nil,
            "recent_files": .array(Array(recent)),
            "session_documents": .array(session),
        ]
    }

    public func listNotes(subfolder: String?, query: String?, limit: Int) -> JSON {
        guard let root = scanRoot(subfolder) else { return [] }

        var files = markdownFiles(root).map { (url: $0, path: relative($0.path)) }
        if let query, !query.trimmingCharacters(in: .whitespaces).isEmpty {
            files = files.map { ($0, FuzzyMatch.score($0.path, query)) }
                .filter { $0.1 >= 0 }
                .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.path.count < $1.0.path.count }
                .map(\.0)
        }

        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyy-MM-dd HH:mm"
        return .array(files.prefix(min(max(limit, 1), 500)).map { file in
            let values = try? file.url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            return [
                "path": .string(file.path),
                "bytes": .int(values?.fileSize ?? 0),
                "modified_at": .string(stamp.string(from: values?.contentModificationDate ?? .distantPast)),
            ]
        })
    }

    // 줄과 칸은 1부터 센다. 칸은 UTF-16 단위다.
    public func searchNotes(query: String, subfolder: String?, limit: Int) -> JSON {
        var hits: [JSON] = []
        guard !query.isEmpty, let root = scanRoot(subfolder) else { return [] }

        let maxHits = min(max(limit, 1), 200)
        for file in markdownFiles(root) {
            let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard size <= NotesService.maxSearchedFileSize, let text = TextFile.read(file) as NSString? else { continue }

            let found = TextSearch.findAll(text, query)
            if found.isEmpty { continue }

            let spans = Outline.lineSpans(text)
            let path = relative(file.path)
            var line = 0
            for index in found {
                while line + 1 < spans.count && spans[line + 1].start <= index { line += 1 }
                var snippet = text.substring(with: NSRange(location: spans[line].start, length: spans[line].end - spans[line].start)).trimmingCharacters(in: .whitespaces)
                if snippet.count > NotesService.maxSnippetLength { snippet = String(snippet.prefix(NotesService.maxSnippetLength)) + "…" }
                hits.append(["path": .string(path), "line": .int(line + 1), "column": .int(index - spans[line].start + 1), "text": .string(snippet)])
                if hits.count >= maxHits { return .array(hits) }
            }
        }
        return .array(hits)
    }

    public func readNote(path input: String, includeOutline: Bool) throws -> JSON {
        let full = try resolve(input)
        guard FileManager.default.fileExists(atPath: full) else { throw ToolError("파일을 찾을 수 없습니다: \(relative(full))") }
        guard let text = TextFile.read(URL(fileURLWithPath: full)) else { throw ToolError("UTF-8 텍스트 파일이 아니라 읽을 수 없습니다.") }

        let unsaved = unsavedEdits(full)
        return [
            "path": .string(relative(full)),
            "full_path": .string(full),
            "newline": text.contains("\r\n") ? "CRLF" : "LF",
            "line_count": .int(NotesService.lines(text).count),
            "has_unsaved_edits": .bool(unsaved != nil),
            "unsaved_warning": JSON(unsaved),
            "headings": includeOutline ? .array(NotesService.headings(text).map { ["line": .int($0.line), "level": .int($0.level), "title": .string($0.title)] }) : nil,
            "links": includeOutline ? .array(NotesService.links(text)) : nil,
            "content": .string(text),
        ]
    }

    // MARK: 템플릿

    public func listTemplates() -> JSON {
        .array(Templates.list(notesRoot).map { ["name": .string($0.name), "relative_path": .string($0.relativePath), "preview": .string($0.preview)] })
    }

    // 이름이 그대로 맞는 템플릿이 먼저이고, 없으면 초성과 부분 일치로 가장 가까운 것을 고른다.
    public func renderTemplate(_ input: String, newline: String = "\n") throws -> (name: String, rendered: String) {
        var query = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty { throw ToolError("템플릿 이름을 입력하세요.") }

        let templates = Templates.list(notesRoot)
        if templates.isEmpty { throw ToolError("템플릿이 없습니다. \(templatesRoot) 폴더에 .md 파일을 추가하세요.") }

        if query.lowercased().hasSuffix(".md") { query = String(query.dropLast(3)) }
        let exact = templates.first { $0.name.compare(query, options: .caseInsensitive) == .orderedSame }
        let fuzzy = templates.map { ($0, FuzzyMatch.score($0.name, query)) }
            .filter { $0.1 >= 0 }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.name.count < $1.0.name.count }
            .first?.0
        guard let match = exact ?? fuzzy else {
            throw ToolError("'\(input)'에 맞는 템플릿을 찾지 못했습니다. 사용 가능: \(templates.map(\.name).joined(separator: ", "))")
        }
        guard let raw = Templates.read(match.fullPath) else { throw ToolError("템플릿을 읽을 수 없습니다: \(match.relativePath)") }
        return (match.name, Templates.render(raw, now(), newline: newline))
    }

    public func renderTemplateResult(_ name: String) throws -> JSON {
        let (resolved, rendered) = try renderTemplate(name)
        return ["name": .string(resolved), "rendered": .string(rendered)]
    }

    // MARK: 파일 고치기

    public func createNote(title input: String, content: String?, template: String?, openInApp: Bool) throws -> JSON {
        guard let note = NotesFolder.newNote(notesRoot, input) else { throw ToolError("유효한 노트 제목을 입력하세요.") }
        if FileManager.default.fileExists(atPath: note.path) { throw ToolError("이미 같은 이름의 노트가 있습니다: \(relative(note.path))") }

        let given = content.map(Templates.unifyNewlines) ?? ""
        let hasContent = !given.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        var body: String
        if let template, !template.trimmingCharacters(in: .whitespaces).isEmpty {
            let rendered = try renderTemplate(template).rendered
            body = hasContent ? "# \(note.title)\n\n\(rendered)\n\n\(given)\n" : "# \(note.title)\n\n\(rendered)\n"
        } else if hasContent {
            // 본문이 제목으로 시작하면 제목을 또 달지 않는다.
            let startsWithTitle = given.drop { $0.isWhitespace }.hasPrefix("# ")
            body = startsWithTitle ? given : "# \(note.title)\n\n\(given)"
            if !body.hasSuffix("\n") { body += "\n" }
        } else {
            body = "# \(note.title)\n\n"
        }

        try write(note.path, body)
        _ = notifyChanged(note.path)
        let opened = openInApp && send(BridgeRequest("open", path: note.path))?.ok == true
        return [
            "path": .string(relative(note.path)),
            "full_path": .string(note.path),
            "title": .string(note.title),
            "opened_in_app": .bool(opened),
        ]
    }

    public func appendNote(path input: String, content: String?, template: String?, withDivider: Bool) throws -> JSON {
        var full = try resolve(input, allowMissingExtension: false)
        if (full as NSString).pathExtension.isEmpty { full += ".md" }
        if let unsaved = unsavedEdits(full) { throw ToolError(unsaved) }

        var existing = ""
        if FileManager.default.fileExists(atPath: full) {
            guard let text = TextFile.read(URL(fileURLWithPath: full)) else { throw ToolError("UTF-8 텍스트 파일이 아니라 수정할 수 없습니다.") }
            existing = text
        }

        let newline = existing.contains("\r\n") ? "\r\n" : "\n"
        var parts: [String] = []
        if let template, !template.trimmingCharacters(in: .whitespaces).isEmpty {
            parts.append(try renderTemplate(template, newline: newline).rendered)
        }
        if let content, !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let unified = Templates.unifyNewlines(content)
            parts.append(newline == "\n" ? unified : unified.replacingOccurrences(of: "\n", with: newline))
        }
        if parts.isEmpty { throw ToolError("추가할 content 또는 template을 지정하세요.") }

        // 붙일 자리는 편집기의 "문서 아래 추가"와 같은 규칙으로 정한다. 구분선을 빼면 빈 줄 하나만 둔다.
        let block = parts.joined(separator: newline + newline)
        let text = existing as NSString
        let place = Templates.placement(text, selectionStart: 0, selectionLength: 0, newline: newline, rendered: block, appendAtBottom: true)
        let insertion = withDivider || place.start == 0 ? place.insertion : newline + newline + block
        try write(full, text.replacingCharacters(in: NSRange(location: place.start, length: place.length), with: insertion) + newline)

        let reloaded = notifyChanged(full)
        return ["path": .string(relative(full)), "appended_length": .int((block as NSString).length), "reloaded_in_app": .bool(reloaded)]
    }

    // 제목 하나의 구역만 바꾼다. 다른 구역과 줄바꿈 방식은 그대로 둔다.
    public func updateSection(path input: String, heading query: String, content: String, replaceHeading: Bool) throws -> JSON {
        let full = try resolve(input)
        guard FileManager.default.fileExists(atPath: full) else { throw ToolError("파일을 찾을 수 없습니다: \(relative(full))") }
        if let unsaved = unsavedEdits(full) { throw ToolError(unsaved) }
        guard let text = TextFile.read(URL(fileURLWithPath: full)) else { throw ToolError("UTF-8 텍스트 파일이 아니라 수정할 수 없습니다.") }

        let newline = text.contains("\r\n") ? "\r\n" : "\n"
        let lines = NotesService.lines(text)
        let headings = NotesService.headings(text)
        let target = try NotesService.findHeading(headings, query: query)
        let start = target.line - 1
        let end = headings.first { $0.line > target.line && $0.level <= target.level }.map { $0.line - 1 } ?? lines.count

        // 다음 제목 앞의 빈 줄은 그대로 둔다.
        var trailingBlanks = 0
        if end < lines.count {
            while end - trailingBlanks > start + 1 && lines[end - trailingBlanks - 1].trimmingCharacters(in: .whitespaces).isEmpty { trailingBlanks += 1 }
        }

        var replacement = replaceHeading ? [] : [lines[start]]
        replacement += NotesService.lines(content)
        replacement += Array(repeating: "", count: trailingBlanks)
        let updated = Array(lines[..<start]) + replacement + Array(lines[end...])
        try write(full, updated.joined(separator: newline))

        let reloaded = notifyChanged(full)
        return ["path": .string(relative(full)), "heading": .string(target.title), "line": .int(target.line), "reloaded_in_app": .bool(reloaded)]
    }

    // MARK: 실행 중인 편집기

    public func activeEditor() -> JSON {
        guard let live = send(BridgeRequest("get_active")), live.ok else {
            return [
                "app_running": false,
                "message": "실행 중인 MdPad 창에 연결하지 못했습니다. 파일 기반 도구(read_note, append_note 등)는 앱 없이도 사용할 수 있습니다.",
            ]
        }
        return [
            "app_running": true,
            "path": JSON(live.path.map(relative)),
            "full_path": JSON(live.path),
            "name": JSON(live.name),
            "is_dirty": .bool(live.isDirty ?? false),
            "is_image": .bool(live.isImage ?? false),
            "is_narrowed": .bool(live.isNarrowed ?? false),
            "newline": live.newline == "\r\n" ? "CRLF" : "LF",
            "caret_offset": .int(live.caretOffset ?? 0),
            "selection_start": .int(live.selectionStart ?? 0),
            "selection_length": .int(live.selectionLength ?? 0),
            "selected_text": JSON(live.selectedText),
            "visible_first_line": .int(live.visibleFirstLine ?? 0),
            "visible_last_line": .int(live.visibleLastLine ?? 0),
            "text_length": .int(live.textLength ?? 0),
            "content": JSON(live.content),
            "open_documents": .array((live.openDocuments ?? []).map {
                ["path": JSON($0.path.map(relative)), "name": .string($0.name), "is_dirty": .bool($0.isDirty), "is_current": .bool($0.isCurrent)]
            }),
        ]
    }

    public func insertInEditor(text: String?, template: String?, mode: String) throws -> JSON {
        guard let active = send(BridgeRequest("get_active")), active.ok else {
            throw ToolError("실행 중인 MdPad 창을 찾지 못했습니다. MdPad를 연 뒤 다시 시도하거나 파일 도구(append_note)를 사용하세요.")
        }

        let newline = active.newline ?? "\n"
        var parts: [String] = []
        if let template, !template.trimmingCharacters(in: .whitespaces).isEmpty {
            parts.append(try renderTemplate(template, newline: newline).rendered)
        }
        if let text, !text.isEmpty { parts.append(text) }
        if parts.isEmpty { throw ToolError("삽입할 text 또는 template을 입력하세요.") }

        let request = BridgeRequest("insert", text: parts.joined(separator: newline + newline), mode: mode)
        let answer = send(request, timeout: 2)
        guard let answer, answer.ok else { throw ToolError(answer?.error ?? "편집기에 삽입하지 못했습니다.") }
        return [
            "ok": true,
            "path": JSON(answer.path.map(relative)),
            "name": JSON(answer.name),
            "mode": JSON(answer.mode),
            "caret_offset": .int(answer.caretOffset ?? 0),
            "text_length": .int(answer.textLength ?? 0),
            "message": JSON(answer.message),
        ]
    }

    public func openNoteInApp(path input: String, splitPane: Bool, heading: String? = nil) throws -> JSON {
        let full = try resolve(input)
        let answer = send(BridgeRequest("open", path: full, splitPane: splitPane, heading: heading), timeout: 2)
        guard let answer, answer.ok else {
            throw ToolError(answer?.error ?? "실행 중인 MdPad 창에서 열지 못했습니다. MdPad가 실행 중인지 확인하세요.")
        }
        return ["ok": true, "path": .string(relative(full)), "split_pane": .bool(splitPane), "message": JSON(answer.message)]
    }

    // 오른쪽 칸에 띄운 초안을 닫는다. 사용자가 초안을 고쳤으면 discardChanges 없이는 앱이 거절한다.
    public func closeDraft(discardChanges: Bool) throws -> JSON {
        let answer = send(BridgeRequest("close_draft", force: discardChanges), timeout: 2)
        guard let answer, answer.ok else { throw ToolError(answer?.error ?? "실행 중인 MdPad 창을 찾지 못했습니다.") }
        return ["ok": true, "message": JSON(answer.message)]
    }

    // MARK: Git

    // 앱의 "지금 동기화"와 같은 일을 한다(GitSync): 바뀐 글을 커밋하고, 원격을 받아 합친 뒤 올린다.
    public func syncNotes() throws -> JSON {
        let root = notesRoot
        guard let sync = GitSync.at(root) else { throw ToolError("글 폴더(\(root))에 origin 원격 저장소가 연결된 Git 저장소가 없습니다.") }

        let files: [String]
        do {
            files = try sync.commitAndPush()
        } catch let error as GitSyncError {
            throw ToolError(error.message)
        }
        // 받아 온 글로 바뀐 파일을 앱이 다시 읽도록 알린다. 고치는 중인 문서는 앱이 그대로 둔다.
        _ = send(BridgeRequest("reload_if_clean"))
        return [
            "ok": true,
            "committed_files": .array(files.map(JSON.string)),
            "message": .string(files.isEmpty ? "Git 원격 저장소와 동기화했습니다." : "글 \(files.count)개를 커밋하고 원격 저장소에 올렸습니다."),
        ]
    }

    // MARK: 저장하지 않은 글

    // 앱에서 저장하지 않고 고치는 중이거나 자동 복구본이 남아 있으면 그 이유를 돌려준다. 그런 파일은 덮어쓰지 않는다.
    public func unsavedEdits(_ fullPath: String) -> String? {
        if let live = send(BridgeRequest("check_dirty", path: fullPath)), live.ok, live.isDirty == true {
            return "'\(relative(fullPath))'은(는) 지금 MdPad에서 저장하지 않은 채 편집 중입니다. 덮어쓰지 않았습니다. 실행 중인 편집기에 직접 반영하려면 insert_in_editor를 사용하거나 먼저 저장하세요."
        }

        let files = FileManager.default
        guard let entries = try? files.contentsOfDirectory(at: recoveryFolder, includingPropertiesForKeys: nil) else { return nil }
        for info in entries where info.pathExtension == "json" {
            guard files.fileExists(atPath: info.deletingPathExtension().appendingPathExtension("md").path),
                  let data = try? Data(contentsOf: info), let saved = try? JSONDecoder().decode(RecoveryInfo.self, from: data),
                  let path = saved.path, FileTree.samePath(FileTreeModel.normalize(path), FileTreeModel.normalize(fullPath)) else { continue }
            return "'\(relative(fullPath))'에 저장되지 않은 자동 복구본이 남아 있어 덮어쓰지 않았습니다. MdPad에서 먼저 확인·저장해 주세요."
        }
        return nil
    }

    // MARK: 글 다루기

    func write(_ path: String, _ text: String) throws {
        do {
            try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try text.write(toFile: path, atomically: true, encoding: .utf8)
        } catch {
            throw ToolError("파일을 쓰지 못했습니다: \(error.localizedDescription)")
        }
    }

    static func lines(_ text: String) -> [String] {
        Templates.unifyNewlines(text).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    }

    // "## 제목 ##"에서 제목만.
    static func headingTitle(_ line: String) -> String {
        let sharp = CharacterSet(charactersIn: "#")
        let front = String(line.trimmingCharacters(in: .whitespaces).drop { $0 == "#" })
        return front.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: sharp).trimmingCharacters(in: .whitespaces)
    }

    // 코드 블록 밖의 제목. 앱의 목차(Outline)와 같은 규칙이고, 줄은 1부터 센다.
    static func headings(_ text: String) -> [(line: Int, level: Int, title: String)] {
        let source = text as NSString
        let spans = Outline.lineSpans(source)
        return Outline.headings(source).map { heading in
            let span = spans[heading.line]
            return (heading.line + 1, heading.level, headingTitle(source.substring(with: NSRange(location: span.start, length: span.end - span.start))))
        }
    }

    static func links(_ text: String) -> [JSON] {
        let source = text as NSString
        return linkPattern.matches(in: text, range: NSRange(location: 0, length: source.length)).map {
            ["label": .string(source.substring(with: $0.range(at: 1))), "target": .string(source.substring(with: $0.range(at: 2)))]
        }
    }
}
