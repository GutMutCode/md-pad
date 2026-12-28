import Foundation
import MdPadCore
import MdPadMcpKit

// 템플릿, 앱과 MCP 서버를 잇는 소켓, MCP 도구. Windows의 tests/logic에 있는 Templates·AppBridge·Mcp 확인을 옮겼다.

// 소켓 경로는 104바이트를 넘을 수 없으므로 임시 폴더의 이름을 짧게 짓는다.
private func scratchFolder() -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mp-" + UUID().uuidString.prefix(8)).standardizedFileURL
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

private func put(_ folder: URL, _ name: String, _ text: String) {
    let file = folder.appendingPathComponent(name)
    try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? text.write(to: file, atomically: true, encoding: .utf8)
}

private func get(_ folder: URL, _ name: String) -> String {
    (try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)) ?? "<없음>"
}

private func moment() -> Date {
    var parts = DateComponents()
    (parts.year, parts.month, parts.day, parts.hour, parts.minute) = (2026, 12, 15, 9, 5)
    return Calendar.current.date(from: parts)!
}

func templateChecks() {
    let notes = scratchFolder()
    defer { try? FileManager.default.removeItem(at: notes) }

    check("templates: no folder is no templates", "\(Templates.list(notes.path).count)", "0")
    put(notes, "_templates/회의.md", "\n\n## 회의 ({{date}})\n- 참석: \n")
    put(notes, "_templates/게임/던전.md", "던전 {{time}}\n")
    put(notes, "_templates/.숨김.md", "숨김\n")
    put(notes, "_templates/그림.png", "png")
    let listed = Templates.list(notes.path)
    check("templates: markdown files by name, folders included", listed.map(\.name).joined(separator: ","), "게임/던전,회의")
    check("templates: the preview is the first line with text", listed.last?.preview ?? "", "## 회의 ({{date}})")
    check("templates: the relative path keeps .md", listed.first?.relativePath ?? "", "게임/던전.md")

    check("templates: date and time are filled in", Templates.render("{{date}} {{time}} / {{datetime}}", moment()), "2026-12-15 09:05 / 2026-12-15 09:05")
    check("templates: line endings follow the document", Templates.render("a\r\nb\nc", moment(), newline: "\r\n") == "a\r\nb\r\nc")

    let sample = try? Templates.createSample(notes.path)
    check("templates: the sample is made", sample.map { FileManager.default.fileExists(atPath: $0) } ?? false)
    put(notes, "_templates/\(Templates.sampleFileName)", "내가 고친 샘플")
    _ = try? Templates.createSample(notes.path)
    check("templates: an existing sample is kept", get(notes, "_templates/\(Templates.sampleFileName)"), "내가 고친 샘플")

    func place(_ text: String, _ append: Bool) -> String {
        let at = Templates.placement(text as NSString, selectionStart: 1, selectionLength: 1, newline: "\n", rendered: "X", appendAtBottom: append)
        return "\(at.start),\(at.length),\(at.insertion)"
    }
    check("templates: at the cursor the selection is replaced", place("abc", false), "1,1,X")
    check("templates: at the bottom a divider goes between", place("글\n\n\n", true), "1,3,\n\n---\n\nX")
    check("templates: an empty document gets no divider", place("\n \n", true), "0,3,X")

    let store = MemoryStore("abc")
    let editor = EditorBuffer(store: store)
    editor.select(1, 1)
    check("templates: inserted at the cursor", Templates.insert(editor, "틀") && store.text as String == "a틀c" && editor.selectionStart == 2)
    check("templates: one undo takes it back", editor.undo() && store.text as String == "abc")
    check("templates: appended at the bottom", Templates.insert(editor, "틀", appendAtBottom: true) && store.text as String == "abc\n\n---\n\n틀")
    editor.readOnly = true
    check("templates: an image takes nothing", !Templates.insert(editor, "틀"))
}

// 앱을 대신해 요청을 받아 적는다.
private final class FakeApp {
    let lock = NSLock()
    var requests: [BridgeRequest] = []
    var dirtyPaths: Set<String> = []
    var server: AppBridgeServer?

    init?(_ socket: String) {
        server = AppBridgeServer(socketPath: socket) { [unowned self] request in
            lock.lock()
            defer { lock.unlock() }
            requests.append(request)
            var response = BridgeResponse(ok: true, path: request.path, name: "지금.md")
            switch request.action {
            case "check_dirty": response.isDirty = request.path.map(dirtyPaths.contains) ?? false
            case "get_active":
                response.newline = "\n"
                response.content = "지금 글"
                response.caretOffset = 3
                response.openDocuments = [BridgeDocumentSummary(path: nil, name: "제목 없음", isDirty: true, isCurrent: true)]
            case "insert":
                response.mode = request.mode
                response.message = "넣었습니다."
            case "reload_if_clean": response.reloaded = true
            default: break
            }
            return response
        }
        if server == nil { return nil }
    }

    func last(_ action: String) -> BridgeRequest? {
        lock.lock()
        defer { lock.unlock() }
        return requests.last { $0.action == action }
    }
}

func bridgeChecks() {
    let folder = scratchFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let socket = folder.appendingPathComponent("b.sock").path

    check("bridge: no app answers nothing", AppBridge.send(BridgeRequest("ping"), timeout: 0.2, socketPath: socket) == nil)

    // 앱이 꺼지면서 남긴 소켓 파일은 치우고 새로 받는다.
    put(folder, "b.sock", "")
    guard let server = AppBridgeServer(socketPath: socket, handler: { request in
        var response = BridgeResponse(ok: true, name: request.action)
        response.content = request.text
        response.textLength = (request.text as NSString?)?.length
        return response
    }) else { return check("bridge: the app listens", false) }

    let long = String(repeating: "한글과 \"따옴표\"\n줄바꿈\t탭 ", count: 20000)
    let echoed = AppBridge.send(BridgeRequest("insert", text: long, mode: "cursor"), socketPath: socket)
    check("bridge: a long text with line breaks goes and comes back whole", echoed?.ok == true && echoed?.name == "insert" && echoed?.content == long)
    check("bridge: a second window does not take the socket", AppBridgeServer(socketPath: socket, handler: { _ in .failure("") }) == nil)
    check("bridge: only the user can use the socket", ((try? FileManager.default.attributesOfItem(atPath: socket)[.posixPermissions]) as? NSNumber)?.intValue == 0o600)

    server.stop()
    check("bridge: closing removes the socket", !FileManager.default.fileExists(atPath: socket))
    check("bridge: after closing nothing answers", AppBridge.send(BridgeRequest("ping"), timeout: 0.2, socketPath: socket) == nil)
    check("bridge: a path too long for a socket is refused", AppBridgeServer(socketPath: "/tmp/" + String(repeating: "a", count: 120), handler: { _ in .failure("") }) == nil)
}

func mcpChecks() {
    let root = scratchFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let notes = root.appendingPathComponent("글")
    let data = root.appendingPathComponent("data")
    let socket = root.appendingPathComponent("b.sock").path
    put(notes, "노트/20261215.md", "오늘 쓴 글\n")
    put(notes, "스토리/폭설.md", "# 폭설\n\n눈이 온다. [지도](../자료/지도.md)\n\n```\n# 제목 아님\n```\n\n## 하나\n\n첫 구역\n\n## 둘 ##\n\n둘째 구역\n\n## 셋\n\n셋째\n")
    put(notes, "윈도우.md", "첫 줄\r\n둘째 줄\r\n")
    put(notes, "_templates/게임_메모.md", "## 게임 메모 ({{date}} {{time}})\n\n- 상황: ")

    let offline = NotesService(dataFolder: data, notesRoot: notes.path, socketPath: socket, now: moment)
    let root_ = FileTreeModel.normalize(notes.path)

    // 앱이 꺼져 있어도 파일 도구는 된다.
    let status = offline.workspaceStatus()
    check("mcp: status without the app", status["app_running"]?.boolValue == false && status["active_document"]?.isNull == true)
    check("mcp: today's note is under 노트", status["today_note"]?.stringValue ?? "", "노트/20261215.md")
    check("mcp: templates are counted", status["template_count"]?.intValue == 1 && status["today_note_exists"]?.boolValue == true)
    check("mcp: no app is said plainly", offline.activeEditor()["app_running"]?.boolValue == false)
    check("mcp: closing a draft needs the app", (try? offline.closeDraft(discardChanges: false)) == nil)
    check("mcp: inserting needs the app", (try? offline.insertInEditor(text: "글", template: nil, mode: "cursor")) == nil)

    func paths(_ list: JSON) -> String { (list.arrayValue ?? []).compactMap { $0["path"]?.stringValue }.joined(separator: ",") }
    check("mcp: notes are found by initial consonants", paths(offline.listNotes(subfolder: nil, query: "ㅍㅅ", limit: 10)), "스토리/폭설.md")
    check("mcp: a subfolder narrows the list", paths(offline.listNotes(subfolder: "노트", query: nil, limit: 10)), "노트/20261215.md")
    check("mcp: a missing subfolder lists nothing", paths(offline.listNotes(subfolder: "없음", query: nil, limit: 10)), "")

    let hit = offline.searchNotes(query: "둘째", subfolder: nil, limit: 10).arrayValue ?? []
    check("mcp: text is found with its line and column", hit.map { "\($0["path"]?.stringValue ?? ""):\($0["line"]?.intValue ?? 0):\($0["column"]?.intValue ?? 0)" }.joined(separator: " "),
          "스토리/폭설.md:15:1 윈도우.md:2:1")

    let read = try? offline.readNote(path: "스토리/폭설", includeOutline: true)
    check("mcp: a note is read without .md", read?["path"]?.stringValue ?? "", "스토리/폭설.md")
    check("mcp: headings skip code blocks", (read?["headings"]?.arrayValue ?? []).map { "\($0["line"]?.intValue ?? 0)\($0["title"]?.stringValue ?? "")" }.joined(separator: ","),
          "1폭설,9하나,13둘,17셋")
    check("mcp: links are listed", (read?["links"]?.arrayValue ?? []).map { "\($0["label"]?.stringValue ?? "")>\($0["target"]?.stringValue ?? "")" }.joined(), "지도>../자료/지도.md")
    check("mcp: CRLF is reported", (try? offline.readNote(path: "윈도우.md", includeOutline: false))?["newline"]?.stringValue ?? "", "CRLF")
    check("mcp: today is a path", (try? offline.resolve("today")) ?? "", root_ + "/노트/20261215.md")

    func refused(_ body: () throws -> JSON) -> String {
        do { _ = try body(); return "" } catch { return (error as? ToolError)?.message ?? "\(error)" }
    }
    check("mcp: outside the notes folder is refused", refused { try offline.readNote(path: "../data/x.md", includeOutline: false) }.contains("밖의 경로"))
    check("mcp: an absolute path outside is refused", refused { try offline.readNote(path: "/etc/hosts", includeOutline: false) }.contains("밖의 경로"))

    check("mcp: a template is found by part of its name", (try? offline.renderTemplate("게임"))?.rendered ?? "", "## 게임 메모 (2026-12-15 09:05)\n\n- 상황: ")
    check("mcp: a missing template names the ones there", refused { try offline.renderTemplateResult("없는것xyz") }.contains("게임_메모"))

    _ = try? offline.createNote(title: "스토리/새 글", content: nil, template: nil, openInApp: false)
    check("mcp: a new note starts with its title", get(notes, "스토리/새_글.md"), "# 새 글\n\n")
    check("mcp: an existing note is not overwritten", refused { try offline.createNote(title: "스토리/새 글", content: "덮어쓰기", template: nil, openInApp: false) }.contains("이미"))
    _ = try? offline.createNote(title: "제목 있는 글", content: "# 내 제목\n본문", template: nil, openInApp: false)
    check("mcp: content with its own title keeps it", get(notes, "제목_있는_글.md"), "# 내 제목\n본문\n")
    _ = try? offline.createNote(title: "틀로 만든 글", content: "덧붙임", template: "게임_메모", openInApp: false)
    check("mcp: a note from a template", get(notes, "틀로_만든_글.md"), "# 틀로 만든 글\n\n## 게임 메모 (2026-12-15 09:05)\n\n- 상황: \n\n덧붙임\n")

    _ = try? offline.appendNote(path: "today", content: "저녁에 덧붙임", template: nil, withDivider: true)
    check("mcp: appended below a divider", get(notes, "노트/20261215.md"), "오늘 쓴 글\n\n---\n\n저녁에 덧붙임\n")
    _ = try? offline.appendNote(path: "today", content: "한 줄 더", template: nil, withDivider: false)
    check("mcp: appended without a divider", get(notes, "노트/20261215.md"), "오늘 쓴 글\n\n---\n\n저녁에 덧붙임\n\n한 줄 더\n")
    _ = try? offline.appendNote(path: "윈도우.md", content: "셋째\n넷째", template: nil, withDivider: false)
    check("mcp: CRLF stays CRLF", get(notes, "윈도우.md") == "첫 줄\r\n둘째 줄\r\n\r\n셋째\r\n넷째\r\n")
    _ = try? offline.appendNote(path: "새로/만든", content: "처음", template: nil, withDivider: true)
    check("mcp: appending to a missing note makes it", get(notes, "새로/만든.md"), "처음\n")
    check("mcp: appending nothing is refused", refused { try offline.appendNote(path: "today", content: " ", template: nil, withDivider: true) }.contains("content"))

    _ = try? offline.updateSection(path: "스토리/폭설.md", heading: "## 둘", content: "새 둘째\n- 항목", replaceHeading: false)
    check("mcp: only that section changes", get(notes, "스토리/폭설.md").components(separatedBy: "## 하나")[1], "\n\n첫 구역\n\n## 둘 ##\n새 둘째\n- 항목\n\n## 셋\n\n셋째\n")
    _ = try? offline.updateSection(path: "스토리/폭설.md", heading: "셋", content: "## 마지막\n끝", replaceHeading: true)
    check("mcp: the heading itself can be replaced", get(notes, "스토리/폭설.md").hasSuffix("- 항목\n\n## 마지막\n끝"))
    put(notes, "겹침.md", "## 메모\n가\n## 메모\n나\n")
    check("mcp: two headings with one name are not guessed", refused { try offline.updateSection(path: "겹침.md", heading: "메모", content: "x", replaceHeading: false) }.contains("여러 개"))
    check("mcp: a missing heading is refused", refused { try offline.updateSection(path: "겹침.md", heading: "없음", content: "x", replaceHeading: false) }.contains("찾지 못했습니다"))

    // 자동 복구본이 남은 글은 덮어쓰지 않는다.
    put(data, "recovery/abc.md", "저장 안 한 글")
    put(data, "recovery/abc.json", "{\"Path\":\"\(root_)/겹침.md\",\"Newline\":\"\\n\"}")
    check("mcp: a note with a recovery copy is not overwritten", refused { try offline.appendNote(path: "겹침.md", content: "x", template: nil, withDivider: true) }.contains("자동 복구본"))
    check("mcp: and stays as it was", get(notes, "겹침.md"), "## 메모\n가\n## 메모\n나\n")
    check("mcp: reading says so", (try? offline.readNote(path: "겹침.md", includeOutline: false))?["has_unsaved_edits"]?.boolValue == true)

    // 앱이 켜져 있을 때.
    guard let app = FakeApp(socket) else { return check("mcp: the fake app listens", false) }
    defer { app.server?.stop() }
    let live = NotesService(dataFolder: data, notesRoot: notes.path, socketPath: socket, now: moment)
    check("mcp: status with the app", live.workspaceStatus()["active_document"]?["name"]?.stringValue ?? "", "지금.md")
    let active = live.activeEditor()
    check("mcp: the open text and cursor are read", active["content"]?.stringValue == "지금 글" && active["caret_offset"]?.intValue == 3 && active["open_documents"]?.arrayValue?.count == 1)

    app.dirtyPaths = [root_ + "/윈도우.md"]
    let before = get(notes, "윈도우.md")
    check("mcp: a note being edited is not overwritten", refused { try live.appendNote(path: "윈도우.md", content: "x", template: nil, withDivider: true) }.contains("편집 중"))
    check("mcp: the edited note stays as it was", get(notes, "윈도우.md") == before)

    let appended = try? live.appendNote(path: "today", content: "앱이 켜진 채", template: nil, withDivider: false)
    check("mcp: after writing the app is told to reload", appended?["reloaded_in_app"]?.boolValue == true && app.last("reload_if_clean")?.path == root_ + "/노트/20261215.md")

    let inserted = try? live.insertInEditor(text: "덧붙일 글", template: "게임", mode: "split_draft")
    check("mcp: the template and the text go to the editor together", app.last("insert")?.text ?? "", "## 게임 메모 (2026-12-15 09:05)\n\n- 상황: \n\n덧붙일 글")
    check("mcp: the mode is passed on", app.last("insert")?.mode == "split_draft" && inserted?["mode"]?.stringValue == "split_draft")
    _ = try? live.openNoteInApp(path: "스토리/폭설", splitPane: true)
    check("mcp: a note is opened in the app by its full path", app.last("open")?.path == root_ + "/스토리/폭설.md" && app.last("open")?.splitPane == true)
    _ = try? live.closeDraft(discardChanges: true)
    check("mcp: closing the draft is passed on", app.last("close_draft")?.force == true)
    _ = try? live.createNote(title: "열어 볼 글", content: nil, template: nil, openInApp: true)
    check("mcp: a new note can be opened right away", app.last("open")?.path == root_ + "/열어_볼_글.md")

    // JSON-RPC.
    let server = McpServer(offline)
    func answer(_ line: String) -> [String: Any]? {
        server.handle(line).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
    }
    let hello = answer(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}"#)
    check("rpc: initialize answers with the client's version", ((hello?["result"] as? [String: Any])?["protocolVersion"] as? String) ?? "", "2025-06-18")
    check("rpc: a notification gets no answer", server.handle(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#) == nil)
    let tools = (answer(#"{"jsonrpc":"2.0","id":"t","method":"tools/list"}"#)?["result"] as? [String: Any])?["tools"] as? [[String: Any]]
    check("rpc: all 25 tools match Windows", (tools ?? []).compactMap { $0["name"] as? String }.joined(separator: " "),
          "get_workspace_status list_notes search_notes read_note list_templates render_template create_note append_note update_section get_backlinks list_open_checkboxes extract_section set_checkbox add_reading_note find_setting save_version list_versions compare_version get_writing_rules record_idea get_active_editor insert_in_editor open_note_in_app close_draft sync_notes")
    check("rpc: required arguments are named", (((tools?[2]["inputSchema"] as? [String: Any])?["required"]) as? [String]) == ["query"])
    check("rpc: a string id comes back as a string", answer(#"{"jsonrpc":"2.0","id":"t","method":"ping"}"#)?["id"] as? String == "t")

    let called = answer(#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"read_note","arguments":{"path":"today","include_outline":false}}}"#)?["result"] as? [String: Any]
    let text = ((called?["content"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
    let body = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
    check("rpc: a tool answers with JSON text", called?["isError"] as? Bool == false && (body?["content"] as? String)?.hasPrefix("오늘 쓴 글") == true)
    check("rpc: the text is easy to read", text.hasPrefix("{\n  \"path\": \"노트/20261215.md\",\n"))
    let failed = answer(#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"read_note","arguments":{"path":"없는 글"}}}"#)?["result"] as? [String: Any]
    check("rpc: a tool's failure is an error result", failed?["isError"] as? Bool == true)
    let unknown = answer(#"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"delete_everything"}}"#)?["result"] as? [String: Any]
    check("rpc: an unknown tool is an error result", unknown?["isError"] as? Bool == true)
    check("rpc: an unknown method is an error", ((answer(#"{"jsonrpc":"2.0","id":5,"method":"resources/list"}"#)?["error"] as? [String: Any])?["code"] as? Int) == -32601)
    check("rpc: broken JSON is a parse error", ((answer("{")?["error"] as? [String: Any])?["code"] as? Int) == -32700)

    check("json: control characters are escaped and Korean is not", (["글": "한\n\"글\"\u{1}/"] as JSON).text(), #"{"글":"한\n\"글\"\u0001/"}"#)
}
