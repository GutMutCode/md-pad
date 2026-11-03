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

## 실행

macOS, 저장소 폴더에서:

```bash
swift run --package-path mac MdPadChecks
```

지금의 사례는 `tests/logic/Program.cs`의 `VimFolding`, `VimNarrow`에서 옮겼습니다. Windows 로직 테스트는 아직 이 파일을 읽지 않습니다.
