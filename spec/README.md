# 동작 명세

Windows 앱(C#)과 macOS 앱(Swift)은 코드를 공유하지 않습니다. 대신 같은 키를 눌렀을 때 같은 글이 나와야 한다는 약속을 이 폴더의 사례로 공유합니다.

## 형식

`cases/*.json`은 사례의 목록입니다.

```json
{
  "name": "제목에서 Tab으로 접음",
  "input": "|# A\na\n\n# B\nb",
  "steps": [
    { "keys": "\t", "shown": "# A...\n# B\nb", "whole": "# A\na\n\n# B\nb" }
  ]
}
```

- `input`: 처음 글. `|`가 커서입니다. 없으면 맨 앞입니다.
- `steps`: 차례로 실행합니다. 앞 단계의 상태가 다음 단계로 이어집니다.
- `keys`: Vim 모드에서 누르는 키. Insert 모드에서는 글자가 그대로 입력되고, `\u001b`는 Esc입니다.
- `search`: `/`로 찾을 글.

단계에서 확인하는 값은 모두 생략할 수 있습니다.

- `shown`: 화면에 보이는 글. 접힌 곳은 `...`입니다.
- `whole`: 저장되는 문서 전체.
- `text`: 편집 명령이 보는 글. 구역만 보기 중에는 그 구역입니다.
- `caret`: 커서를 `|`로 표시한 `text`.
- `narrowed`: 구역만 보기 중인지.
- `hasMessage`: 상태 표시줄에 알림이 있는지.

줄바꿈은 `\n`으로 비교합니다.

`commands/*.json`은 메뉴나 단축키 명령 하나의 사례입니다.

- `input`: 처음 글. `|`가 커서이고, 표처럼 글에 `|`가 있으면 `«»`로 커서를, `«글»`로 선택을 표시합니다.
- `command`, `args`: 실행할 명령과 인자.
- `expected`: 커서를 `|`로 표시한 결과. 글이 바뀌었으면 실행 취소 한 번으로 글과 선택이 돌아와야 합니다.
- `refused`: 명령이 거부되고 글이 그대로여야 합니다.
- `returns`: 명령이 돌려주는 값만 봅니다.

`functions/*.json`은 함수 하나의 입력(`args`)과 결과(`expect`)입니다. `null`은 "없음"입니다.

`typing/pairs.json`은 짝 글자 사례입니다. `input`과 `expected`는 커서를 `|`로, 고른 글을 `«글»`로 표시합니다. `typed`의 글자를 하나씩 치고, `\b`는 Backspace, `\n`은 Enter입니다. 짝 글자 규칙이 고치지 않는 글자는 평소처럼 들어갑니다. Vim의 `.`이 되풀이할 닫는 글자는 `functions/pairs.json`의 `pendingClosers`입니다.

`themes/*.json`은 두 앱의 색 테마입니다. 형식과 색의 출처는 [themes/NOTICE.md](themes/NOTICE.md)에 있습니다.

`highlight/markdown.json`은 편집기의 마크다운 색 칠하기입니다. `text`를 칠한 결과를 칠하는 차례대로 `종류:칠한 글`로 적습니다. 겹치면 뒤의 것이 이깁니다. 종류는 `heading1`~`heading6`, `codeBlock`, `marker`, `quote`, `link`, `url`, `strong`, `emphasis`, `code`입니다.

`functions/preview-jump.json`의 `previewJump`는 미리보기에서 두 번 누른 자리의 원본 위치입니다. 인자는 글, 누른 블록의 줄, 다음 블록의 줄(없으면 -1), 누른 자리 앞과 뒤의 보이는 글이고, 결과는 커서를 `|`로 표시한 글입니다.

`functions/sidebar.json`의 `sidebarIndent`는 사이드바 한 줄의 들여쓰기입니다. 인자는 깊이, 한 단계의 폭, 화살표와 이름의 폭, 줄의 폭, 커서 줄인지, `…`의 폭이고, 결과는 들여쓰기와 `…`를 둘지입니다.

`preview/render.json`은 미리보기가 마크다운(`markdown`)을 그린 HTML(`html`)입니다. 두 앱은 같은 글을 같은 모양으로 그려야 하므로 `data-line`까지 글자 하나하나 같아야 합니다. 줄바꿈 문자(`\r`)와 앞뒤 공백만 맞추고 비교합니다. 그리지 않는 문법(`^위첨자^` 등)도 글 그대로 나온다는 사례로 둡니다. 결과는 Windows의 Markdig이 기준이고, macOS의 markdown-it을 그에 맞춥니다.

## 실행

macOS, 저장소 폴더에서:

```bash
swift run --package-path mac MdPadChecks
```

미리보기 사례는 Node로 확인합니다. Windows에서도 됩니다.

```bash
cd mac/Preview && npm test
```

사례는 `tests/logic/Program.cs`에서 옮겼습니다. `commands/emphasis.json`만은 Windows 테스트가 없어 `EmphasisToggle.cs`의 동작을 읽고 썼습니다. Windows 로직 테스트는 `preview/render.json`, `typing/pairs.json`, `functions/pairs.json`, `functions/sidebar.json`, `functions/preview-jump.json`, `themes/*.json`, `highlight/markdown.json`만 읽고, 나머지 파일은 아직 읽지 않습니다. 짝 글자 사례는 Windows 앱의 편집기에 글자를 실제로 넣어 확인합니다.
