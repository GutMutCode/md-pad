import MdPadMcpKit

// AI 에이전트(Antigravity, Claude Code 등)가 띄우는 로컬 MCP 서버. 표준 입출력으로 요청을 받는다.
let service = NotesService()
McpServer(service).run()
// 클라이언트가 연결을 닫았다. 아직 올리지 않은 글을 올리고 끝낸다.
service.backgroundSync.flush()
