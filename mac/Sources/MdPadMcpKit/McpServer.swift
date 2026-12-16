import Foundation

// 표준 입출력으로 주고받는 JSON-RPC 2.0 MCP 서버. 한 줄에 메시지 하나다. Windows의 mcp/McpServer.cs와 같은 도구를 낸다.
public final class McpServer {
    let service: NotesService

    public init(_ service: NotesService) {
        self.service = service
    }

    public func run() {
        while let line = readLine(strippingNewline: true) {
            if line.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            guard let answer = handle(line) else { continue }
            print(answer)
            fflush(stdout)
        }
    }

    // 답할 것이 없는 알림이면 nil.
    public func handle(_ raw: String) -> String? {
        let cleaned = raw.hasPrefix("\u{FEFF}") ? String(raw.dropFirst()) : raw
        guard let parsed = try? JSONSerialization.jsonObject(with: Data(cleaned.utf8)) else {
            return McpServer.failure(.null, -32700, "Parse error").text()
        }
        guard let request = parsed as? [String: Any] else { return McpServer.failure(.null, -32600, "Invalid Request").text() }

        let method = request["method"] as? String ?? ""
        guard let rawID = request["id"], !(rawID is NSNull), !method.hasPrefix("notifications/") else { return nil }
        let id = JSON(any: rawID)
        let params = request["params"] as? [String: Any] ?? [:]

        let result: JSON
        switch method {
        case "initialize": result = McpServer.initialize(params)
        case "ping": result = [:]
        case "tools/list": result = ["tools": McpServer.tools]
        case "tools/call": result = call(params["name"] as? String ?? "", params["arguments"] as? [String: Any] ?? [:])
        default: return McpServer.failure(id, -32601, "Method not found: \(method)").text()
        }
        return (["jsonrpc": "2.0", "id": id, "result": result] as JSON).text()
    }

    static func failure(_ id: JSON, _ code: Int, _ message: String) -> JSON {
        ["jsonrpc": "2.0", "id": id, "error": ["code": .int(code), "message": .string(message)]]
    }

    static func initialize(_ params: [String: Any]) -> JSON {
        [
            "protocolVersion": .string(params["protocolVersion"] as? String ?? "2024-11-05"),
            "capabilities": ["tools": [:]],
            "serverInfo": ["name": "mdpad-mcp", "version": "0.1.0"],
            "instructions": "MdPad local notes, templates, and live editor MCP server. Always respect unsaved edits in MdPad and use insert_in_editor (mode: split_draft or cursor) when editing an open document interactively. After a split_draft is applied to the note or rejected, call close_draft so the draft pane does not linger.",
        ]
    }

    func call(_ name: String, _ args: [String: Any]) -> JSON {
        func string(_ key: String) -> String? { args[key] as? String }
        func int(_ key: String, _ fallback: Int) -> Int { (args[key] as? NSNumber)?.intValue ?? fallback }
        func bool(_ key: String, _ fallback: Bool) -> Bool { args[key] as? Bool ?? fallback }

        do {
            let data: JSON
            switch name {
            case "get_workspace_status": data = service.workspaceStatus()
            case "list_notes": data = service.listNotes(subfolder: string("subfolder"), query: string("query"), limit: int("limit", 100))
            case "search_notes": data = service.searchNotes(query: string("query") ?? "", subfolder: string("subfolder"), limit: int("limit", 50))
            case "read_note": data = try service.readNote(path: string("path") ?? "", includeOutline: bool("include_outline", true))
            case "list_templates": data = service.listTemplates()
            case "render_template": data = try service.renderTemplateResult(string("name") ?? "")
            case "create_note":
                data = try service.createNote(title: string("title") ?? "", content: string("content"), template: string("template"), openInApp: bool("open_in_app", false))
            case "append_note":
                data = try service.appendNote(path: string("path") ?? "", content: string("content"), template: string("template"), withDivider: bool("with_divider", true))
            case "update_section":
                data = try service.updateSection(path: string("path") ?? "", heading: string("heading") ?? "", content: string("content") ?? "", replaceHeading: bool("replace_heading", false))
            case "get_active_editor": data = service.activeEditor()
            case "insert_in_editor": data = try service.insertInEditor(text: string("text"), template: string("template"), mode: string("mode") ?? "cursor")
            case "open_note_in_app": data = try service.openNoteInApp(path: string("path") ?? "", splitPane: bool("split_pane", false))
            case "close_draft": data = try service.closeDraft(discardChanges: bool("discard_changes", false))
            case "sync_notes": data = try service.syncNotes()
            default: throw ToolError("Unknown tool: \(name)")
            }
            return ["content": [["type": "text", "text": .string(data.text(pretty: true))]], "isError": false]
        } catch {
            let message = (error as? ToolError)?.message ?? error.localizedDescription
            return ["content": [["type": "text", "text": .string(message)]], "isError": true]
        }
    }

    // MARK: 도구 목록

    static func tool(_ name: String, _ description: String, required: [String] = [], _ properties: (String, String, String)...) -> JSON {
        var schema: [(key: String, value: JSON)] = [
            ("type", "object"),
            ("properties", .object(properties.map { ($0.0, ["type": .string($0.1), "description": .string($0.2)]) })),
        ]
        if !required.isEmpty { schema.append(("required", .array(required.map(JSON.string)))) }
        return ["name": .string(name), "description": .string(description), "inputSchema": .object(schema)]
    }

    static let tools: JSON = [
        tool("get_workspace_status",
             "MdPad 글 폴더, 오늘 노트, 템플릿 수, 최근 파일, 세션 문서, Git 동기화 가능 여부와 실행 중인 MdPad 편집기 상태를 조회한다."),
        tool("list_notes",
             "MdPad 글 폴더 안의 마크다운(.md) 노트 목록을 조회한다. 한글 초성이나 키워드로 필터링할 수 있다.",
             ("subfolder", "string", "글 폴더 기준 하위 폴더 경로 (선택)"),
             ("query", "string", "파일 경로/이름 퍼지 검색어 (한글 초성 지원, 선택)"),
             ("limit", "integer", "최대 반환 개수 (기본 100)")),
        tool("search_notes",
             "MdPad 글 폴더의 노트 본문 전체에서 키워드를 검색해 파일 경로·줄 번호·일치 줄을 반환한다.",
             required: ["query"],
             ("query", "string", "찾을 글자 또는 문구"),
             ("subfolder", "string", "검색할 하위 폴더 (선택)"),
             ("limit", "integer", "최대 결과 개수 (기본 50)")),
        tool("read_note",
             "특정 노트(또는 'today')의 본문, 줄바꿈 형식, 헤딩 목차, 링크, 미저장 편집 여부를 읽는다.",
             required: ["path"],
             ("path", "string", "글 폴더 기준 상대 경로 또는 'today'"),
             ("include_outline", "boolean", "헤딩 목차와 링크 포함 여부 (기본 true)")),
        tool("list_templates",
             "노트 루트의 _templates/ 폴더에 있는 마크다운 템플릿 목록과 첫 줄 미리보기를 반환한다."),
        tool("render_template",
             "_templates/의 템플릿을 읽어 {{date}}, {{time}}, {{datetime}} 변수를 현재 시각 기준으로 치환해 반환한다.",
             required: ["name"],
             ("name", "string", "템플릿 이름 또는 상대 경로 (한글 초성/부분 일치 지원)")),
        tool("create_note",
             "MdPad 규칙(띄어쓰기→_, '# 제목')으로 새 노트를 만든다. 이미 파일이 있으면 덮어쓰지 않는다.",
             required: ["title"],
             ("title", "string", "새 노트 제목 ('폴더/제목'으로 하위 폴더 지정 가능)"),
             ("content", "string", "초기 본문 내용 (선택)"),
             ("template", "string", "초기 본문에 사용할 _templates/ 템플릿 이름 (선택)"),
             ("open_in_app", "boolean", "생성 후 실행 중인 MdPad 창에서 바로 열지 여부 (기본 false)")),
        tool("append_note",
             "기존 노트나 오늘 노트('today') 맨 아래에 내용 또는 템플릿을 안전하게 추가한다. MdPad에서 미저장 편집 중이면 덮어쓰지 않고 막는다.",
             required: ["path"],
             ("path", "string", "글 폴더 기준 상대 경로 또는 'today'"),
             ("content", "string", "추가할 마크다운 본문 (선택)"),
             ("template", "string", "추가할 _templates/ 템플릿 이름 (선택)"),
             ("with_divider", "boolean", "기존 내용 뒤에 --- 구분선을 넣을지 여부 (기본 true)")),
        tool("update_section",
             "노트의 특정 마크다운 헤딩 구역만 안전하게 교체한다. 문서의 다른 구역과 줄바꿈 형식을 보존하며 미저장 편집 중이면 차단한다.",
             required: ["path", "heading", "content"],
             ("path", "string", "글 폴더 기준 상대 경로 또는 'today'"),
             ("heading", "string", "수정할 헤딩 제목 텍스트"),
             ("content", "string", "헤딩 아래에 들어갈 새 본문 내용"),
             ("replace_heading", "boolean", "헤딩 줄 자체도 content로 교체할지 여부 (기본 false)")),
        tool("get_active_editor",
             "실행 중인 MdPad 창에 현재 열려 있는 문서, 커서 위치, 선택한 텍스트, 열린 탭 목록을 실시간으로 읽는다."),
        tool("insert_in_editor",
             "실행 중인 MdPad 편집기에 텍스트나 렌더링된 템플릿을 실시간으로 넣는다. 실행 취소 1회로 복구 가능하며, split_draft 모드는 오른쪽 분할 칸에 초안을 띄운다. 띄운 초안을 문서에 적용했거나 쓰지 않게 되면 close_draft로 닫는다.",
             ("text", "string", "삽입할 마크다운 텍스트 (선택)"),
             ("template", "string", "렌더링해 삽입할 _templates/ 템플릿 이름 (선택)"),
             ("mode", "string", "'cursor'(커서/선택 위치 삽입, 기본), 'append'(문서 끝 --- 추가), 'split_draft'(오른쪽 분할 칸에 새 초안 문서로 열기)")),
        tool("open_note_in_app",
             "실행 중인 MdPad 창에서 지정한 노트(또는 'today')를 연다.",
             required: ["path"],
             ("path", "string", "글 폴더 기준 상대 경로 또는 'today'"),
             ("split_pane", "boolean", "오른쪽 분할 칸으로 열지 여부 (기본 false)")),
        tool("close_draft",
             "insert_in_editor의 split_draft로 오른쪽 칸에 띄운 초안과 그 칸을 닫는다. 초안을 원래 문서에 적용한 직후에 부른다. 사용자가 초안을 고쳤으면 거절하므로, 고친 글을 반영했거나 버려도 될 때만 discard_changes를 켠다.",
             ("discard_changes", "boolean", "사용자가 고친 초안도 버리고 닫을지 여부 (기본 false)")),
        tool("sync_notes",
             "MdPad 글 폴더의 변경 사항을 Git으로 커밋하고 원격 저장소와 동기화(pull --rebase & push)한다. 사용자가 요청했을 때만 실행한다."),
    ]
}
