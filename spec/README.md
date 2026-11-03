# 동작 명세

Windows 앱(C#)과 macOS 앱(Swift)은 코드를 공유하지 않습니다. 대신 같은 키를 눌렀을 때 같은 글이 나와야 한다는 약속을 이 폴더의 사례로 공유합니다.

미리보기가 그리는 모양은 두 앱이 달라도 됩니다. 변환기가 달라서(Windows는 Markdig, macOS는 markdown-it) `==형광펜==` 같은 확장 문법은 한쪽에서만 그려질 수 있습니다. 같아야 하는 것은 키와 명령의 동작입니다.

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

## 실행

macOS, 저장소 폴더에서:

```bash
swift run --package-path mac MdPadChecks
```

사례는 `tests/logic/Program.cs`에서 옮겼습니다. `commands/emphasis.json`만은 Windows 테스트가 없어 `EmphasisToggle.cs`의 동작을 읽고 썼습니다. Windows 로직 테스트는 아직 이 파일들을 읽지 않습니다.
