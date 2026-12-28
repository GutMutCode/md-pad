import AppKit
import MdPadCore

// 로컬 MCP 서버(MdPadMcp)가 실행 중인 편집기에 하는 부탁을 처리한다. Windows의 MainWindow.Bridge.cs와 같다.
// AI 에이전트가 지금 열린 글과 커서를 읽고, 글을 끼워 넣고, 노트를 열게 한다.
extension AppDelegate {
    // 자가 검사는 사용자의 앱이 쓰는 소켓을 건드리지 않도록 받지 않는다.
    func initBridge() {
        guard !CommandLine.arguments.contains("--self-test") else { return }
        bridge = AppBridgeServer(socketPath: AppBridge.socketPath(in: AppDelegate.dataFolder)) { [weak self] request in
            // 요청은 뒤 스레드로 오므로 편집기는 메인 스레드에서 다룬다.
            DispatchQueue.main.sync { self?.handleBridge(request) ?? .failure("MdPad가 꺼지는 중입니다.") }
        }
    }

    func stopBridge() {
        bridge?.stop()
        bridge = nil
    }

    func handleBridge(_ request: BridgeRequest) -> BridgeResponse {
        switch request.action {
        case "ping": return BridgeResponse(ok: true, path: current.path?.path, name: current.name)
        case "get_active": return bridgeActive()
        case "insert": return bridgeInsert(request.text ?? "", request.mode ?? "cursor")
        case "open": return bridgeOpen(request.path, splitPane: request.splitPane ?? false, heading: request.heading)
        case "compare": return bridgeCompare(request.path)
        case "check_dirty": return bridgeCheckDirty(request.path)
        case "reload_if_clean": return bridgeReloadIfClean(request.path)
        case "close_draft": return bridgeCloseDraft(force: request.force ?? false)
        default: return .failure("알 수 없는 브리지 명령입니다: \(request.action)")
        }
    }

    // 지금 문서의 글 전체와 커서. 구역만 보기 중에도 자리는 문서 전체 기준이다.
    func bridgeActive() -> BridgeResponse {
        var response = bridgePlace()
        response.isDirty = current.isDirty
        response.isImage = current.isImage
        response.isNarrowed = editor.isNarrowed
        response.newline = editor.newline
        response.selectionStart = editor.selectionStart + editor.base
        response.selectionLength = editor.selectionLength
        response.selectedText = editor.selectedText
        response.content = current.text
        let lines = visibleLines()
        response.visibleFirstLine = lines.first
        response.visibleLastLine = lines.last
        response.openDocuments = documents.items.map {
            BridgeDocumentSummary(path: $0.path?.path, name: $0.name, isDirty: $0.isDirty, isCurrent: $0 === current)
        }
        return response
    }

    // 화면에 보이는 첫 줄과 마지막 줄(문서 전체 기준, 1부터). 스크롤만 하며 읽을 때 사용자가 보는 곳이다.
    func visibleLines() -> (first: Int, last: Int) {
        guard !current.isImage, let container = view.textContainer, let scroll = view.enclosingScrollView else { return (0, 0) }
        let text = current.text as NSString
        guard text.length > 0 else { return (1, 1) }
        layout.ensureLayout(for: container)
        let visible = scroll.documentVisibleRect.offsetBy(dx: -view.textContainerOrigin.x, dy: -view.textContainerOrigin.y)
        let glyphs = layout.glyphRange(forBoundingRect: visible, in: container)
        guard glyphs.length > 0 else { return (0, 0) }
        let chars = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let map = OutlineMap(text)
        let first = map.locate(min(chars.location, text.length)) + 1
        let last = map.locate(min(max(chars.location, NSMaxRange(chars) - 1), text.length)) + 1
        return (first, last)
    }

    func bridgePlace() -> BridgeResponse {
        var response = BridgeResponse(ok: true, path: current.path?.path, name: current.name)
        response.caretOffset = editor.selectionStart + editor.base
        response.textLength = (current.text as NSString).length
        return response
    }

    func bridgeInsert(_ text: String, _ mode: String) -> BridgeResponse {
        let mode = mode.trimmingCharacters(in: .whitespaces).lowercased()
        let unified = Templates.unifyNewlines(text)
        if picker.isOpen { picker.close() }
        if isDashboardOpen { hideDashboard(focusEditor: true) }
        if view.hasMarkedText() { view.unmarkText() }

        // 초안은 지금 글을 건드리지 않고 오른쪽 칸의 새 문서로 띄워서, 나란히 놓고 견주게 한다.
        if mode == "split_draft" {
            splitPane(sideBySide: true, path: nil)
            showDocument(makeDocument())
            _ = externalEdit { Templates.insert(editor, unified) }
            view.vim?.afterExternalEdit(enterInsert: false)
            bridgeDrafts.append((current, current.text))
            notice("AI 초안을 오른쪽 칸에 열었습니다.")
            var response = bridgePlace()
            response.mode = "split_draft"
            response.message = "오른쪽 분할 칸에 새 초안 문서를 열었습니다."
            return response
        }

        if editor.readOnly { return .failure("현재 열려 있는 문서가 읽기 전용(이미지)이라 삽입할 수 없습니다.") }

        let append = mode == "append"
        let newline = editor.newline
        let body = newline == "\n" ? unified : unified.replacingOccurrences(of: "\n", with: newline)
        guard externalEdit({ Templates.insert(editor, body, appendAtBottom: append) }) else { return .failure("편집기에 텍스트를 삽입하지 못했습니다.") }

        view.vim?.afterExternalEdit(enterInsert: true)
        view.needsDisplay = true
        updateStatus()
        notice(append ? "문서 맨 아래에 내용을 추가했습니다." : "커서 위치에 내용을 삽입했습니다.")
        var response = bridgePlace()
        response.mode = append ? "append" : "cursor"
        response.message = append ? "문서 맨 아래에 추가했습니다(⌘Z로 복구 가능)." : "커서 위치에 삽입했습니다(⌘Z로 복구 가능)."
        return response
    }

    func bridgeOpen(_ path: String?, splitPane split: Bool, heading: String? = nil) -> BridgeResponse {
        guard let url = bridgeURL(path) else { return .failure("열 파일 경로가 비어 있습니다.") }
        if picker.isOpen { picker.close() }
        if isDashboardOpen { hideDashboard(focusEditor: true) }

        let problem: String?
        if split {
            problem = splitPane(sideBySide: true, path: url.path)
        } else {
            view.vim?.recordJump()
            problem = openOrCreate(url)
        }
        if let problem { return .failure(problem) }

        // 제목을 찾지 못해도 노트는 열렸으므로 그렇게 알린다.
        var place = ""
        if let heading, !heading.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !current.isImage {
            editor.widen()
            if let start = NoteLinks.headingStart(editor.text, query: heading) {
                goTo(start, record: false)
            } else {
                place = " '\(heading)' 제목은 찾지 못했습니다."
            }
        }

        if window.isMiniaturized { window.deminiaturize(nil) }
        var response = BridgeResponse(ok: true, path: current.path?.path, name: current.name)
        response.message = (split ? "오른쪽 분할 칸에 '\(current.name)'을 열었습니다." : "'\(current.name)'을 열었습니다.") + place
        return response
    }

    func bridgeCheckDirty(_ path: String?) -> BridgeResponse {
        let open = bridgeURL(path).flatMap(findDocument)
        var response = BridgeResponse(ok: true, path: open?.path?.path, name: open?.name)
        response.isDirty = open?.isDirty ?? false
        return response
    }

    // MCP 서버가 파일을 고친 뒤에 부른다. 그 문서가 열려 있고 고치는 중이 아니면 다시 읽는다.
    // 경로가 없으면(동기화로 여러 파일이 바뀐 뒤) 열린 문서를 모두 살핀다.
    func bridgeReloadIfClean(_ path: String?) -> BridgeResponse {
        refreshSidebarFiles()
        var response = BridgeResponse(ok: true)
        guard let url = bridgeURL(path) else {
            response.reloaded = !reloadChanged { _ in true }.reloaded.isEmpty
            return response
        }

        // 글 폴더의 파일이 바뀌었으니 앱에서 저장한 것처럼 조금 뒤에 Git으로 올린다.
        pushLater(url.path)
        refreshReadingMarks()
        guard let open = findDocument(url) else {
            response.reloaded = false
            return response
        }
        let result = reloadChanged { $0 === open }
        response.path = url.path
        response.name = open.name
        response.isDirty = open.isDirty
        response.reloaded = !result.reloaded.isEmpty
        return response
    }

    // AI가 띄운 초안을 닫는다: 초안을 띄운 칸을 닫고 초안 문서는 묻지 않고 버린다. 초안을 적용했거나 쓰지 않기로 했을 때 부른다.
    // 사용자가 초안을 고쳤으면 그 글을 잃지 않도록 force 없이는 닫지 않는다.
    func bridgeCloseDraft(force: Bool) -> BridgeResponse {
        bridgeDrafts.removeAll { draft in !documents.items.contains { $0 === draft.document } }
        var response = BridgeResponse(ok: true)
        guard !bridgeDrafts.isEmpty else {
            response.message = "닫을 초안이 없습니다."
            return response
        }
        if !force, bridgeDrafts.contains(where: { $0.document.text != $0.text }) {
            return .failure("사용자가 초안을 고쳤습니다. 닫지 않았습니다. 고친 글을 get_active_editor로 읽어 반영했거나 버려도 되면 discard_changes를 true로 다시 부르세요.")
        }

        if picker.isOpen { picker.close() }
        if isDashboardOpen { hideDashboard(focusEditor: true) }
        if view.hasMarkedText() { view.unmarkText() }
        let count = bridgeDrafts.count
        for draft in bridgeDrafts {
            // 초안을 보여 주는 칸으로 가서 닫으면 그 전에 있던 칸으로 돌아간다.
            while panes.count > 1, let pane = panes.first(where: { $0.document === draft.document }) {
                usePane(pane)
                closePane()
            }
            removeDocument(draft.document)
        }
        bridgeDrafts = []
        notice("AI 초안을 닫았습니다.")
        response.path = current.path?.path
        response.name = current.name
        response.message = "초안 \(count)개와 그 칸을 닫았습니다."
        return response
    }

    func bridgeURL(_ path: String?) -> URL? {
        guard let path, !path.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL
    }
}
