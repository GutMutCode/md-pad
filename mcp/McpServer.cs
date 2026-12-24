using System.IO;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace MdPad.Mcp;

// 표준 입출력(stdio) 기반 JSON-RPC 2.0 MCP 서버.
sealed class McpServer(MdPadNotesService service)
{
    static readonly JsonSerializerOptions JsonOut = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping,
    };

    static readonly JsonSerializerOptions PrettyJson = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        WriteIndented = true,
        Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping,
    };

    public async Task RunAsync(TextReader input, TextWriter output)
    {
        while (await input.ReadLineAsync() is { } line)
        {
            if (string.IsNullOrWhiteSpace(line)) continue;
            var response = HandleMessage(line);
            if (response is null) continue;

            await output.WriteLineAsync(response.ToJsonString(JsonOut));
            await output.FlushAsync();
        }
    }

    public JsonObject? HandleMessage(string rawJson)
    {
        rawJson = rawJson.TrimStart('\uFEFF');
        JsonNode? parsed;
        try
        {
            parsed = JsonNode.Parse(rawJson);
        }
        catch (JsonException ex)
        {
            return ErrorResponse(null, -32700, $"Parse error: {ex.Message}");
        }

        if (parsed is not JsonObject req)
            return ErrorResponse(null, -32600, "Invalid Request");

        var hasId = req.TryGetPropertyValue("id", out var idNode) && idNode is not null;
        var method = req["method"]?.GetValue<string>() ?? "";
        var @params = req["params"] as JsonObject;

        // 알림(notification)에는 응답하지 않는다.
        if (!hasId || method.StartsWith("notifications/", StringComparison.Ordinal))
            return null;

        var id = idNode!.DeepClone();
        try
        {
            return method switch
            {
                "initialize" => OkResponse(id, HandleInitialize(@params)),
                "ping" => OkResponse(id, new JsonObject()),
                "tools/list" => OkResponse(id, new JsonObject { ["tools"] = ToolDefinitions() }),
                "tools/call" => OkResponse(id, HandleToolCall(@params)),
                _ => ErrorResponse(id, -32601, $"Method not found: {method}"),
            };
        }
        catch (Exception ex)
        {
            return ErrorResponse(id, -32603, ex.Message);
        }
    }

    static JsonObject HandleInitialize(JsonObject? @params)
    {
        var protocol = @params?["protocolVersion"]?.GetValue<string>() ?? "2024-11-05";
        return new JsonObject
        {
            ["protocolVersion"] = protocol,
            ["capabilities"] = new JsonObject
            {
                ["tools"] = new JsonObject(),
            },
            ["serverInfo"] = new JsonObject
            {
                ["name"] = "mdpad-mcp",
                ["version"] = "0.1.0",
            },
            ["instructions"] = "MdPad local notes, templates, and live editor MCP server. Always respect unsaved edits in MdPad and use insert_in_editor (mode: split_draft or cursor) when editing an open document interactively. After a split_draft is applied to the note or rejected, call close_draft so the draft pane does not linger. While talking with the user about their writing, record decisions, ideas and open questions with record_idea as they come up, without waiting to be asked. Before drafting or rewriting a scene, read get_writing_rules, and keep every draft with save_version so no earlier version is lost.",
        };
    }

    JsonObject HandleToolCall(JsonObject? @params)
    {
        var name = @params?["name"]?.GetValue<string>() ?? "";
        var args = @params?["arguments"] as JsonObject ?? new JsonObject();

        (object? data, string? error) = name switch
        {
            "get_workspace_status" => (service.GetWorkspaceStatus(), null),
            "list_notes" => (service.ListNotes(
                GetString(args, "subfolder"),
                GetString(args, "query"),
                GetInt(args, "limit", 100)), null),
            "search_notes" => (service.SearchNotes(
                GetString(args, "query") ?? "",
                GetString(args, "subfolder"),
                GetInt(args, "limit", 50)), null),
            "read_note" => service.ReadNote(
                GetString(args, "path") ?? "",
                GetBool(args, "include_outline", true)),
            "list_templates" => (service.ListTemplates(), null),
            "render_template" => RenderTemplateResult(GetString(args, "name") ?? ""),
            "create_note" => service.CreateNote(
                GetString(args, "title") ?? "",
                GetString(args, "content"),
                GetString(args, "template"),
                GetBool(args, "open_in_app", false)),
            "append_note" => service.AppendNote(
                GetString(args, "path") ?? "",
                GetString(args, "content"),
                GetString(args, "template"),
                GetBool(args, "with_divider", true)),
            "update_section" => service.UpdateSection(
                GetString(args, "path") ?? "",
                GetString(args, "heading") ?? "",
                GetString(args, "content") ?? "",
                GetBool(args, "replace_heading", false)),
            "get_backlinks" => service.GetBacklinks(
                GetString(args, "path") ?? "",
                GetInt(args, "limit", 100)),
            "list_open_checkboxes" => service.ListOpenCheckboxes(
                GetString(args, "subfolder"),
                GetString(args, "query"),
                GetInt(args, "limit", 100)),
            "extract_section" => service.ExtractSection(
                GetString(args, "path") ?? "",
                GetString(args, "heading") ?? "",
                GetString(args, "title")),
            "set_checkbox" => service.SetCheckbox(
                GetString(args, "path") ?? "",
                GetString(args, "text") ?? "",
                GetBool(args, "checked", true),
                GetInt(args, "line", 0)),
            "add_reading_note" => service.AddReadingNote(
                GetString(args, "path"),
                GetString(args, "comment") ?? "",
                GetString(args, "quote")),
            "find_setting" => service.FindSetting(
                GetString(args, "path"),
                GetString(args, "word") ?? ""),
            "save_version" => service.SaveVersion(
                GetString(args, "path"),
                GetString(args, "heading"),
                GetString(args, "text"),
                GetString(args, "title")),
            "list_versions" => service.ListVersions(GetString(args, "path")),
            "compare_version" => service.CompareVersion(GetString(args, "path") ?? ""),
            "get_writing_rules" => service.GetWritingRules(GetString(args, "path")),
            "record_idea" => service.RecordIdea(
                GetString(args, "text") ?? "",
                GetString(args, "kind"),
                GetString(args, "speaker"),
                GetString(args, "about")),
            "get_active_editor" => (service.GetActiveEditor(), null),
            "insert_in_editor" => service.InsertInEditor(
                GetString(args, "text"),
                GetString(args, "template"),
                GetString(args, "mode") ?? "cursor"),
            "open_note_in_app" => service.OpenNoteInApp(
                GetString(args, "path") ?? "",
                GetBool(args, "split_pane", false),
                GetString(args, "heading")),
            "close_draft" => service.CloseDraft(
                GetBool(args, "discard_changes", false)),
            "sync_notes" => service.SyncNotes(),
            _ => (null, $"Unknown tool: {name}"),
        };

        if (error is not null)
        {
            return new JsonObject
            {
                ["content"] = new JsonArray
                {
                    new JsonObject { ["type"] = "text", ["text"] = error },
                },
                ["isError"] = true,
            };
        }

        var text = JsonSerializer.Serialize(data, PrettyJson);
        return new JsonObject
        {
            ["content"] = new JsonArray
            {
                new JsonObject { ["type"] = "text", ["text"] = text },
            },
            ["isError"] = false,
        };
    }

    (object?, string?) RenderTemplateResult(string name)
    {
        var (resolvedName, rendered, err) = service.RenderTemplate(name);
        if (err is not null) return (null, err);
        return (new { name = resolvedName, rendered }, null);
    }

    static JsonArray ToolDefinitions() => new(
        Tool("get_workspace_status",
            "MdPad 글 폴더, 오늘 노트, 템플릿 수, 최근 파일, 세션 문서, Git 동기화 가능 여부와 실행 중인 MdPad 편집기 상태를 조회한다.",
            Schema()),
        Tool("list_notes",
            "MdPad 글 폴더 안의 마크다운(.md) 노트 목록을 조회한다. 한글 초성이나 키워드로 필터링할 수 있다.",
            Schema(
                Prop("subfolder", "string", "글 폴더 기준 하위 폴더 경로 (선택)"),
                Prop("query", "string", "파일 경로/이름 퍼지 검색어 (한글 초성 지원, 선택)"),
                Prop("limit", "integer", "최대 반환 개수 (기본 100)"))),
        Tool("search_notes",
            "MdPad 글 폴더의 노트 본문 전체에서 키워드를 검색해 파일 경로·줄 번호·일치 줄을 반환한다.",
            Schema(["query"],
                Prop("query", "string", "찾을 글자 또는 문구"),
                Prop("subfolder", "string", "검색할 하위 폴더 (선택)"),
                Prop("limit", "integer", "최대 결과 개수 (기본 50)"))),
        Tool("read_note",
            "특정 노트(또는 'today')의 본문, 줄바꿈 형식, 헤딩 목차, 링크, 미저장 편집 여부를 읽는다.",
            Schema(["path"],
                Prop("path", "string", "글 폴더 기준 상대 경로 또는 'today'"),
                Prop("include_outline", "boolean", "헤딩 목차와 링크 포함 여부 (기본 true)"))),
        Tool("list_templates",
            "노트 루트의 _templates/ 폴더에 있는 마크다운 템플릿 목록과 첫 줄 미리보기를 반환한다.",
            Schema()),
        Tool("render_template",
            "_templates/의 템플릿을 읽어 {{date}}, {{time}}, {{datetime}} 변수를 현재 시각 기준으로 치환해 반환한다.",
            Schema(["name"],
                Prop("name", "string", "템플릿 이름 또는 상대 경로 (한글 초성/부분 일치 지원)"))),
        Tool("create_note",
            "MdPad 규칙(띄어쓰기→_, '# 제목')으로 새 노트를 만든다. 이미 파일이 있으면 덮어쓰지 않는다.",
            Schema(["title"],
                Prop("title", "string", "새 노트 제목 ('폴더/제목'으로 하위 폴더 지정 가능)"),
                Prop("content", "string", "초기 본문 내용 (선택)"),
                Prop("template", "string", "초기 본문에 사용할 _templates/ 템플릿 이름 (선택)"),
                Prop("open_in_app", "boolean", "생성 후 실행 중인 MdPad 창에서 바로 열지 여부 (기본 false)"))),
        Tool("append_note",
            "기존 노트나 오늘 노트('today') 맨 아래에 내용 또는 템플릿을 안전하게 추가한다. MdPad에서 미저장 편집 중이면 덮어쓰지 않고 막는다.",
            Schema(["path"],
                Prop("path", "string", "글 폴더 기준 상대 경로 또는 'today'"),
                Prop("content", "string", "추가할 마크다운 본문 (선택)"),
                Prop("template", "string", "추가할 _templates/ 템플릿 이름 (선택)"),
                Prop("with_divider", "boolean", "기존 내용 뒤에 --- 구분선을 넣을지 여부 (기본 true)"))),
        Tool("update_section",
            "노트의 특정 마크다운 헤딩 구역만 안전하게 교체한다. 문서의 다른 구역과 줄바꿈 형식을 보존하며 미저장 편집 중이면 차단한다.",
            Schema(["path", "heading", "content"],
                Prop("path", "string", "글 폴더 기준 상대 경로 또는 'today'"),
                Prop("heading", "string", "수정할 헤딩 제목 텍스트"),
                Prop("content", "string", "헤딩 아래에 들어갈 새 본문 내용"),
                Prop("replace_heading", "boolean", "헤딩 줄 자체도 content로 교체할지 여부 (기본 false)"))),
        Tool("get_backlinks",
            "이 노트를 가리키는 링크가 있는 노트와 줄을 찾는다. 노트를 옮기거나 고치기 전에 어디에서 이어지는지 볼 때 쓴다. 저장된 파일을 보고, 코드 안의 링크와 자기 자신의 링크는 뺀다.",
            Schema(["path"],
                Prop("path", "string", "글 폴더 기준 상대 경로 또는 'today'"),
                Prop("limit", "integer", "최대 반환 개수 (기본 100)"))),
        Tool("list_open_checkboxes",
            "여러 노트의 빈 체크박스(- [ ] 글)를 모아 노트·줄·속한 제목과 함께 반환한다. 답하지 않은 질문이나 남은 할 일을 볼 때 쓴다. 저장된 파일을 보고, 글이 없는 체크박스·코드·_templates/는 뺀다.",
            Schema(
                Prop("subfolder", "string", "찾을 하위 폴더 (선택)"),
                Prop("query", "string", "글·노트 경로·제목에 모두 들어 있어야 할 낱말들 (띄어쓰기로 나눔, 선택)"),
                Prop("limit", "integer", "최대 반환 개수 (기본 100)"))),
        Tool("extract_section",
            "제목 하나의 구역을 하위 제목까지 새 노트로 옮기고 원래 자리에 링크를 남긴다. 새 노트에는 '나온 곳' 링크가 붙고, 옮긴 글의 상대 링크는 같은 파일을 가리키게 고친다. 같은 이름의 노트가 있거나 미저장 편집 중이면 옮기지 않는다.",
            Schema(["path", "heading"],
                Prop("path", "string", "글 폴더 기준 상대 경로 또는 'today'"),
                Prop("heading", "string", "옮길 구역의 제목 텍스트"),
                Prop("title", "string", "새 노트 제목. 원래 노트의 폴더에 만들고 '폴더/제목'으로 그 하위 폴더를 지정할 수 있다 (기본: 구역의 제목)"))),
        Tool("set_checkbox",
            "노트에서 글이 맞는 체크박스 하나를 표시하거나 표시를 지운다. 맞는 것이 여럿이면 고치지 않고 줄 번호를 알려 준다. 미저장 편집 중이면 차단한다.",
            Schema(["path", "text"],
                Prop("path", "string", "글 폴더 기준 상대 경로 또는 'today'"),
                Prop("text", "string", "체크박스 뒤의 글 (전체 또는 일부)"),
                Prop("checked", "boolean", "true면 표시, false면 지움 (기본 true)"),
                Prop("line", "integer", "같은 글이 여럿일 때 고를 줄 번호 (선택)"))),
        Tool("add_reading_note",
            "사용자가 글을 읽다가 '여기 걸려', '이 문장 지루해'처럼 말하면 원고를 고치지 않고 그 자리에 메모를 붙인다. 메모는 글 옆의 '이름_읽기메모.md'에 체크박스로 쌓이고, 앱은 인용한 글자에 밑줄을 긋는다. 어디인지 말하지 않았으면 get_active_editor의 선택한 글과 화면에 보이는 줄(visible_first_line~visible_last_line)로 짐작하고, 그래도 모르면 묻는다. 고친 메모는 set_checkbox로 표시한다.",
            Schema(["comment"],
                Prop("comment", "string", "걸린 까닭. 사용자의 말을 그대로 살려 쓴다"),
                Prop("quote", "string", "메모를 붙일 글자. 글의 한 줄 안에서 글자 그대로, 한 곳만 맞게 고른다 (기본: 앱에서 고른 글, 없으면 글 전체에 대한 메모)"),
                Prop("path", "string", "읽는 글의 경로 (기본: 앱에서 지금 보는 글)"))),
        Tool("find_setting",
            "원고에 나온 단어를 설정 노트에서 찾아 항목의 이름·설명·줄 번호를 반환한다. 읽는 글과 가장 가까운 폴더에서 이름에 설정·세계관·용어·인물이 든 노트를 보고, 제목·표의 첫 칸·굵은 글로 시작하는 목록을 항목으로 본다. 원고의 설정이나 까닭을 물으면 짐작하기 전에 먼저 쓴다.",
            Schema(["word"],
                Prop("word", "string", "찾을 단어 (조사가 붙어도 됨)"),
                Prop("path", "string", "원고의 경로 (기본: 앱에서 지금 보는 글)"))),
        Tool("save_version",
            "장면의 지금 글이나 초안을 버전으로 남긴다. 사용자의 장면을 고쳐 쓰기 전에, 그리고 대화에서 장면 초안을 새로 쓸 때마다 부탁이 없어도 남겨 앞의 초안을 잃지 않게 한다. 원래 글은 고치지 않는다. 버전은 글 옆의 _버전/글이름/ 폴더에 쌓이고, 마지막 버전과 같으면 새로 만들지 않는다.",
            Schema([],
                Prop("path", "string", "장면이 든 글의 경로. 초안을 아직 글에 넣지 않았으면 그 이야기의 노트 (기본: 앱에서 지금 보는 글)"),
                Prop("heading", "string", "남길 장면의 제목 (기본: 앱에서 커서가 있는 장면, 앱에서 보는 글이 아니면 글 전체)"),
                Prop("text", "string", "아직 글에 넣지 않은 초안을 남길 때 그 글"),
                Prop("title", "string", "text를 남길 때 장면의 제목. 같은 장면은 늘 같은 제목으로 쓴다"))),
        Tool("list_versions",
            "글에 남겨 둔 버전의 경로·시각·장면 제목을 새것부터 반환한다. 내용은 read_note로 읽는다.",
            Schema([],
                Prop("path", "string", "글의 경로 (기본: 앱에서 지금 보는 글)"))),
        Tool("compare_version",
            "실행 중인 MdPad에서 지금 글과 남겨 둔 버전을 좌우로 띄우고 다른 곳을 칠한다. 사용자가 앞의 초안과 견주어 보고 싶어 할 때 쓴다.",
            Schema(["path"],
                Prop("path", "string", "list_versions나 save_version이 준 버전의 경로"))),
        Tool("get_writing_rules",
            "글과 가장 가까운 글쓰기 규칙 노트(이름에 '규칙'이 든 노트)에서 규칙과 설명을 구역(section)과 규칙이 나온 노트의 링크(sources)까지 읽는다. 장면을 쓸 때는 문장 규칙, 줄거리를 짤 때는 이야기 규칙처럼 하는 일에 맞는 구역을 따른다. 사용자의 글이나 장면을 쓰거나 고치기 전에 읽고 따른다.",
            Schema([],
                Prop("path", "string", "쓰려는 글의 경로 (기본: 앱에서 지금 보는 글)"))),
        Tool("record_idea",
            "글이나 작품을 두고 대화하다가 사용자가 정한 것, 떠올린 생각, 답하지 않은 질문이 나오면 적어 달라고 하지 않아도 그때마다 한 줄씩 '아이디어_모음.md'에 쌓는다. 날짜별로 모이고 같은 줄은 다시 적지 않는다. 글쓰기와 상관없는 말, 회사 일, 다른 사람의 사적인 일은 적지 않는다. 적은 뒤에는 무엇을 적었는지 짧게 알린다.",
            Schema(["text", "speaker"],
                Prop("text", "string", "적을 생각 한 가지. 사용자의 말을 그대로 살리고, 하지 않은 말을 보태지 않는다"),
                Prop("speaker", "string", "꺼낸 사람: 'user' 또는 'ai'. ai면 줄에 (AI)가 붙는다. AI가 꺼냈고 사용자가 분명히 받아들이지 않은 말은 ai다"),
                Prop("kind", "string", "'idea'(기본), 'decision'(사용자가 분명히 정한 것), 'question'(아직 답하지 않은 질문, 빈 체크박스로 적음)"),
                Prop("about", "string", "이야기하는 글이나 작품 폴더의 경로. 그 폴더에 쌓는다 (기본: 글 폴더의 맨 위)"))),
        Tool("get_active_editor",
            "실행 중인 MdPad 창에 현재 열려 있는 문서, 커서 위치, 선택한 텍스트, 화면에 보이는 줄, 열린 탭 목록을 실시간으로 읽는다.",
            Schema()),
        Tool("insert_in_editor",
            "실행 중인 MdPad 편집기에 텍스트나 렌더링된 템플릿을 실시간으로 넣는다. Ctrl+Z 1회로 복구 가능하며, split_draft 모드는 오른쪽 분할 칸에 초안을 띄운다. 띄운 초안을 문서에 적용했거나 쓰지 않게 되면 close_draft로 닫는다.",
            Schema(
                Prop("text", "string", "삽입할 마크다운 텍스트 (선택)"),
                Prop("template", "string", "렌더링해 삽입할 _templates/ 템플릿 이름 (선택)"),
                Prop("mode", "string", "'cursor'(커서/선택 위치 삽입, 기본), 'append'(문서 끝 --- 추가), 'split_draft'(오른쪽 분할 칸에 새 초안 문서로 열기)"))),
        Tool("open_note_in_app",
            "실행 중인 MdPad 창에서 지정한 노트(또는 'today')를 연다. heading을 주면 그 제목으로 간다.",
            Schema(["path"],
                Prop("path", "string", "글 폴더 기준 상대 경로 또는 'today'"),
                Prop("split_pane", "boolean", "오른쪽 분할 칸으로 열지 여부 (기본 false)"),
                Prop("heading", "string", "연 뒤 커서를 옮길 제목 텍스트 (선택)"))),
        Tool("close_draft",
            "insert_in_editor의 split_draft로 오른쪽 칸에 띄운 초안과 그 칸을 닫는다. 초안을 원래 문서에 적용한 직후에 부른다. 사용자가 초안을 고쳤으면 거절하므로, 고친 글을 반영했거나 버려도 될 때만 discard_changes를 켠다.",
            Schema(
                Prop("discard_changes", "boolean", "사용자가 고친 초안도 버리고 닫을지 여부 (기본 false)"))),
        Tool("sync_notes",
            "MdPad 글 폴더의 변경 사항을 Git으로 커밋하고 원격 저장소와 동기화(pull --rebase & push)한다. 사용자가 요청했을 때만 실행한다.",
            Schema())
    );

    static JsonObject Tool(string name, string description, JsonObject inputSchema) => new()
    {
        ["name"] = name,
        ["description"] = description,
        ["inputSchema"] = inputSchema,
    };

    static (string Name, JsonObject Def) Prop(string name, string type, string description) =>
        (name, new JsonObject { ["type"] = type, ["description"] = description });

    static JsonObject Schema(params (string Name, JsonObject Def)[] props) => Schema([], props);

    static JsonObject Schema(string[] required, params (string Name, JsonObject Def)[] props)
    {
        var properties = new JsonObject();
        foreach (var (name, def) in props) properties[name] = def;

        var schema = new JsonObject
        {
            ["type"] = "object",
            ["properties"] = properties,
        };
        if (required.Length > 0)
        {
            var req = new JsonArray();
            foreach (var name in required) req.Add(name);
            schema["required"] = req;
        }
        return schema;
    }

    static JsonObject OkResponse(JsonNode id, JsonObject result) => new()
    {
        ["jsonrpc"] = "2.0",
        ["id"] = id,
        ["result"] = result,
    };

    static JsonObject ErrorResponse(JsonNode? id, int code, string message) => new()
    {
        ["jsonrpc"] = "2.0",
        ["id"] = id,
        ["error"] = new JsonObject
        {
            ["code"] = code,
            ["message"] = message,
        },
    };

    static string? GetString(JsonObject args, string key) =>
        args[key] is JsonValue v && v.TryGetValue<string>(out var s) ? s : null;

    static int GetInt(JsonObject args, string key, int fallback) =>
        args[key] is JsonValue v && v.TryGetValue<int>(out var n) ? n : fallback;

    static bool GetBool(JsonObject args, string key, bool fallback) =>
        args[key] is JsonValue v && v.TryGetValue<bool>(out var b) ? b : fallback;
}
