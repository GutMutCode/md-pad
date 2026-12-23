# MdPad Plugin for Antigravity

로컬 마크다운 에디터 **MdPad**의 글 폴더, `_templates/`, 오늘 노트, Git 동기화와 실행 중인 MdPad 편집기(Named Pipe)를 Antigravity AI 에이전트에 연결합니다.

## 포함 구성
- **MCP 서버 (`MdPad.Mcp`)**: 노트 검색(한글 초성 지원)·읽기·목차 조회·템플릿 렌더링·구역 안전 수정·구역을 새 노트로 빼기·가리키는 노트 찾기·빈 체크박스 모으기와 표시·오늘 노트 기록·실행 중 편집기 실시간 조회 및 삽입(`cursor` / `append` / `split_draft`)·Git 동기화
- **규칙 (`rules/AGENTS.md`)**: 미저장 편집 덮어쓰기 방지, 실행 중 편집기 우선 활용, 사용자 확인 없는 삭제/동기화 금지
- **스킬 (`skills/mdpad-workflow/SKILL.md`)**: 일일 기록, 템플릿 삽입, 실시간 초안 작성, 구역 편집 워크플로우
