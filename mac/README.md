# MdPad for macOS

Windows 앱과 같은 기능을 Swift와 AppKit으로 만든 macOS 앱입니다. 두 앱은 코드를 공유하지 않고, 같은 키에 같은 결과를 내야 한다는 약속을 [spec/](../spec/README.md)의 사례로 공유합니다.

기능과 Vim 키, 사이드바 키, 찾기 키는 [저장소의 README](../README.md)와 같습니다. 이 문서는 Mac에서 다른 점만 적습니다.

## 설치와 실행

Xcode 없이 Command Line Tools만 있으면 됩니다.

```bash
mac/install.sh
```

`~/Applications/MdPad.app`에 설치됩니다. `.md` 파일을 MdPad로 열려면 파일을 고르고 정보 가져오기(⌘I) → 다음으로 열기 → MdPad → 모두 변경을 누릅니다.

고치면서 확인할 때는 앱으로 묶지 않고 바로 실행합니다. 몇 초면 빌드됩니다.

```bash
swift run --package-path mac MdPad 파일.md
```

## 확인

```bash
swift run --package-path mac MdPadChecks
```

창 없이 `spec/`의 사례와 Windows 로직 테스트에서 옮긴 확인을 모두 돌립니다.

```bash
swift build --package-path mac --product MdPad && mac/.build/debug/MdPad --self-test
```

실제 NSTextView를 띄워 숨긴 줄과 꾸밈 기호의 배치, 한글 조합, 물리 키, 칸 나누기, Git 동기화, 메뉴와 단축키 표가 맞는지 봅니다. Git 동기화는 임시 원격 저장소로 보고, 사용자의 글 폴더는 건드리지 않습니다. 창을 앞으로 가져오지 않으므로 글을 쓰는 중에도 돌릴 수 있습니다. 실행 취소 묶음은 키를 누를 때마다 나뉘는데, 자체 검사는 한 이벤트 안에서 돌기 때문에 실행 취소 확인은 새 글에서 합니다.

## Windows와 다른 키

앱의 단축키는 Ctrl 대신 Cmd, Alt 대신 Option입니다. Vim의 Ctrl 키(`Ctrl+R`, `Ctrl+O`, `Ctrl+D`, 칸을 옮기는 `Ctrl+H` `J` `K` `L` 등)는 그대로 Ctrl입니다. 그래서 Windows처럼 Vim 모드에서 `Ctrl+O`, `Ctrl+I`, `Ctrl+W`의 뜻이 바뀌는 일이 없습니다.

| Windows | macOS |
| --- | --- |
| Ctrl+Alt+F 찾아 바꾸기 | ⌥⌘F |
| Ctrl+Shift+K 링크 넣기 | ⌘K |
| F3 없음 | ⌘G, ⇧⌘G 다음·이전 찾은 곳 |
| Ctrl+Y 다시 실행 | ⇧⌘Z |
| F11 전체 화면 집중 모드 | ⌃⌘F (macOS 15는 fn F로도 보여 줌) |
| 집중 모드 키 없음 | ⌃⌘↩ |
| Space s s 줄 찾기 | ⌥⌘L도 됨 |
| 최근 파일 키 없음 | ⌘E |
| 문서 목록 키 없음 | ⇧⌘B |
| Ctrl+Alt+N 글 폴더 열기 | ⌥⌘N |
| Ctrl+Alt+D 오늘 노트 열기 | ⇧⌘D |
| Ctrl+Alt+M 제목으로 새 노트 | ⇧⌘M |
| Ctrl+Shift+T 템플릿 넣기 | ⇧⌘T |
| Ctrl+Alt+E 구역을 새 노트로 빼기 | ⌥⌘E |
| Ctrl+Alt+B 이 노트를 가리키는 노트 | ⌥⌘B |
| Ctrl+Alt+Q 빈 체크박스 모아 보기 | ⌥⌘Q |
| Ctrl+Alt+R 읽기 메모 남기기 | ⌥⌘R |
| Ctrl+Alt+Shift+R 읽기 메모 모아 보기 | ⌥⇧⌘R |
| Ctrl+Alt+S 설정에서 찾기 | ⌥⌘S |
| Ctrl+Alt+V 장면의 버전 남기기 | ⌥⌘V |
| Ctrl+Alt+Shift+V 장면의 버전과 견주기 | ⌥⇧⌘V |
| Ctrl+Alt+G 글쓰기 규칙 띄우기·닫기 | ⌥⌘G |
| Ctrl+, 설정 | ⌘, (MdPad 메뉴의 "설정…"과 파일 메뉴의 "Git 동기화 설정…") |
| Alt+F4 끝내기 | ⌘Q (묻지 않고 끝내고, 저장하지 않은 글은 다음 실행 때 복구). `Space q q`는 Windows처럼 하나씩 물음 |
| 찾기 막대의 Alt+A | ⌥A |
| 사이드바의 Alt+Shift+H/L | ⌥⇧H/L |
| 사이드바의 Delete | ⌦ (fn+Delete) |
| 사이드바의 커서 줄 이름이 넘치면 끝을 자름 | 가운데를 잘라 확장자를 남김 |

단축키 찾기(F1, ⇧⌘P)에서 Windows의 키 이름(`ctrl+shift+h`, `alt+up`)으로 입력해도 맞는 Mac 키를 찾습니다.

## 템플릿과 AI 에이전트

- 템플릿 넣기(⇧⌘T, Vim 모드는 `Space n t`, 서식 메뉴)는 글 폴더의 `_templates/`에 둔 `.md` 파일을 골라 넣습니다. Return은 커서 자리에, Shift+Return은 문서 맨 아래에 구분선(`---`)과 함께 넣고, `{{date}}`·`{{time}}`·`{{datetime}}`은 지금 시각으로 바뀝니다. 템플릿이 없으면 기본 템플릿(`게임_메모.md`, `작품_분석.md`)을 만들어 줍니다. 넣은 글은 실행 취소 한 번으로 되돌아갑니다.
- 앱 안에 MCP 서버(`MdPad.app/Contents/MacOS/MdPadMcp`)가 들어 있어서, AI 에이전트가 노트를 찾고 읽고, 구역 하나만 고치고, 구역을 새 노트로 빼고, 가리키는 노트와 빈 체크박스를 모아 보고, 읽기 메모·설정 찾기·아이디어 쌓기·장면 버전 저장 및 비교·글쓰기 규칙 읽기를 하며, 지금 열린 글과 커서·화면에 보이는 줄을 읽어 그 자리에 글을 넣거나 오른쪽 칸에 초안을 띄우고 닫습니다(`close_draft`). 도구는 Windows의 [mcp/](../mcp)와 같은 25개이고, 앱이 꺼져 있어도 고친 글을 약 1분 뒤 Git에 자동으로 올립니다(`BackgroundSync`). 앱에서 저장하지 않고 고치는 중인 글과 자동 복구본이 남은 글은 파일을 덮어쓰지 않습니다.
- `install.sh`는 Antigravity가 있으면(`~/.gemini/config`) [plugin/](../plugin)을 `~/.gemini/config/plugins/mdpad`에 넣고 이 MCP 서버에 잇습니다. 다른 에이전트는 이 실행 파일을 표준 입출력 MCP 서버로 등록합니다. 예: `claude mcp add mdpad ~/Applications/MdPad.app/Contents/MacOS/MdPadMcp`
- 실행 중인 앱과 MCP 서버는 `~/Library/Application Support/MdPad/bridge.sock`(유닉스 소켓, 사용자만 접근)으로 이야기합니다. Windows는 Named Pipe입니다. 앱이 꺼져 있어도 파일을 다루는 도구는 됩니다.

## 그 밖에 다른 점

- 앱 아이콘(`MdPad.icns`)은 [assets/icon.svg](../assets/icon.svg)에서 [assets/make-icons.sh](../assets/make-icons.sh)로 만들어 넣어 둡니다. Windows 아이콘도 같은 원본에서 나옵니다.
- 글꼴은 Windows와 같은 [assets/fonts](../assets/fonts/README.md)의 Maple Mono NF KR을 `build.sh`가 앱의 `Resources/fonts`에 넣고, 앱이 설치 없이 그 앱에서만 쓰도록 등록합니다. `swift run`으로 띄우면 저장소의 `assets/fonts`를 읽습니다. 한자는 설치된 Maple Mono NF CN, 없으면 시스템 글꼴로 나옵니다.
- 꾸밈 기호 숨기기는 TextKit 1의 글리프를 숨기거나 빈칸으로 바꾸고, 제목 아이콘과 체크박스 기호는 그 빈칸 위에 그립니다. 커서 줄이 바뀔 때 그 줄만 다시 배치하도록 배치는 필요한 곳만 합니다(`allowsNonContiguousLayout`).
- 글 속 이미지도 같은 방법입니다. 커서가 없는 줄에서는 이미지 글의 첫 글자를 그림 폭의 빈칸(제어 글자)으로 바꾸고 나머지를 숨긴 뒤 그 자리에 그림을 그리고, 커서 줄은 첫 줄 조각을 그림만큼 높여 그 위에 그림을 늘어놓습니다. 그림은 ImageIO로 뒤에서 읽고 사진의 방향대로 세웁니다.
- 숨기는 글(꾸밈 기호와 이미지)은 앞 글과 따로 배치되도록 언어를 영문으로 정해 둡니다. 앞 글과 한 묶음이면 숨긴 글 안에서 기호나 공백 뒤에 오는 한글이 배치할 때 폭을 되찾아, `[할 일](할일.md)`의 주소 자리가 비어 보였습니다(Maple Mono NF KR에서만).
- 이미지 주소가 `/`로 시작하면 링크처럼 작업 폴더 기준이라, Windows의 `C:/…` 같은 전체 경로는 없습니다. WebP는 macOS가 따로 설치한 것 없이 그립니다.
- Git 동기화의 로그인은 git이 쓰는 자격 증명(키체인, SSH 키)이 맡습니다. Windows는 Git Credential Manager입니다.
- 미리보기는 없지만, 미리보기를 두 번 누른 자리를 찾던 `PreviewJump.swift`는 두 앱이 함께 보는 [spec/functions/preview-jump.json](../spec/functions/preview-jump.json)의 사례를 맞추려고 남겨 둡니다. Windows의 `PreviewHtml.cs`와 같습니다.
- 숨김 파일은 neotree 규칙에 macOS의 숨김(점으로 시작하는 이름 포함)을 더합니다. 이름에 `:`는 쓸 수 없습니다.
- 지운 파일은 macOS 휴지통으로 갑니다.
- [글 폴더](../README.md#글-폴더)는 `~/Documents/MdPad`이고, 문서 폴더가 OneDrive 안이면 `~/MdPad`입니다. 문서 폴더는 링크를 따라간 실제 위치로 판단합니다. iCloud Drive의 "데스크탑 및 문서 폴더"를 켜 두었다면 `~/Documents`는 iCloud로 동기화됩니다.
- 자동 복구 복사본은 `~/Library/Application Support/MdPad/recovery`에 씁니다. 창마다 쥔 잠금은 flock입니다.
- 설정(Vim 모드, 글자 크기, 줄 번호, 제목 크게, 꾸밈 기호 숨기기, 글 속 이미지 보기, Git 자동 동기화, 고른 글 폴더, 작업 폴더, 창의 자리)은 macOS 기본 설정에 둡니다. 끝낼 때의 작업 상태(열린 파일, 커서, 사이드바, 집중 모드)는 `~/Library/Application Support/MdPad/session.json`에 두고, Windows 앱과 같은 모양입니다. `swift run`으로 띄운 앱은 번들 ID가 없어서 설치한 앱과 설정을 따로 둡니다.
- 짝 글자가 고친 글은 실행 취소 한 번에 따로 되돌아갑니다. Windows는 이어서 친 글과 함께 되돌립니다.
- 한 앱이 창 하나를 씁니다. 이미 떠 있을 때 파일을 열면 새 창이 아니라 탭으로 엽니다.
- Windows는 화면 오류가 나도 프로그램이 꺼지지 않게 막지만, Swift는 오류로 꺼지는 것을 막을 수 없습니다. 꺼져도 자동 복구가 2초 전까지의 글을 살립니다.

## 구성

- `Sources/MdPadCore/` — 화면과 상관없는 편집 논리. Windows의 같은 이름 파일을 옮겼습니다.
  - `EditorBuffer.swift` 편집 명령이 보는 글, `Documents.swift` 문서·마크·점프, `Outline.swift`·`OutlineEditing.swift` 구조 편집, `Folds.swift` 접기, `VimMode.swift` Vim, `Emphasis.swift` 굵게·기울임, `AutoPairs.swift` 짝 글자, `TextSearch.swift`, `Links.swift`, `NoteLinks.swift` 구역 빼기·가리키는 노트·빈 체크박스, `ReadingNotes.swift` 읽기 메모, `SettingTerms.swift` 설정 노트 찾기, `IdeaNotes.swift` 아이디어 모음, `SceneVersions.swift`·`TextDiff.swift` 장면 버전과 비교, `WritingRules.swift` 글쓰기 규칙, `AiMarks.swift` AI 말 구분, `Finder.swift` 찾기 창, `FileTree.swift`·`Sidebar.swift` 사이드바, `FileIcons.swift` 사이드바 아이콘, `PreviewJump.swift` 미리보기를 두 번 누른 자리(사례 확인용), `Theme.swift` 색 테마, `MarkdownHighlight.swift` 편집기의 마크다운 색 칠하기, `MarkdownImages.swift` 글에서 이미지 찾기와 이미지 주소가 가리키는 파일, `Recovery.swift` 자동 복구, `NotesFolder.swift` 글 폴더, `KeyGuide.swift` 단축키 표, `LineNumbering.swift` 줄 번호와 상대 줄 번호에 쓸 글, `GitSync.swift` 글 폴더의 Git 동기화, `FoldMemory.swift` 파일마다 접힘 기억
- `Sources/MdPad/` — AppKit 앱. `EditorView.swift`가 접힌 줄을 숨기고 글 속 이미지와 읽기 메모 밑줄을 그리며(TextKit 1) 한글 입력 상태에서도 물리 키로 Vim 키를 받습니다. `ImageCache.swift`는 그림 파일을 뒤에서 읽어 두고 바뀌면 다시 읽습니다. `LineNumbers.swift`는 편집기 왼쪽의 줄 번호 칸, `EditorLook.swift`는 제목 크기·꾸밈 기호 숨기기·굵게와 기울임 글꼴, `EditorPane.swift`는 칸 나누기와 이미지 파일을 연 칸에 덮는 그림, `NoteLinkCommands.swift`는 구역 빼기·백링크·빈 체크박스, `ReadingCommands.swift`는 읽기 메모와 설정 찾기, `VersionCommands.swift`는 장면 버전 저장과 나란히 견주기, `RulesPanel.swift`는 오른쪽 글쓰기 규칙 패널, `Sync.swift`·`ClosingPush.swift`는 Git 동기화를 앱에 잇는 부분, `NoteCommands.swift`는 오늘 노트와 제목으로 새 노트입니다.
- `Sources/MdPadMcpKit/`, `Sources/MdPadMcp/` — MCP 서버. `NotesService.swift`·`NotesService.Links.swift`·`NotesService.Writing.swift`가 도구의 본체이고 `BackgroundSync.swift`가 앱이 꺼졌을 때의 자동 Git 올리기를, `McpServer.swift`가 JSON-RPC를 맡습니다. 템플릿(`Templates.swift`)과 앱을 잇는 소켓(`AppBridge.swift`)은 `MdPadCore`에 있고, 앱 쪽은 `TemplateCommands.swift`·`BridgeCommands.swift`입니다. Windows의 `Templates.cs`·`AppBridge.cs`·`MainWindow.Bridge.cs`·`mcp/`를 옮겼습니다.
- `Sources/MdPadChecks/` — 창 없이 도는 확인. Windows의 `tests/logic`에서 옮겼습니다.
- `build.sh`, `install.sh`, `Info.plist`
