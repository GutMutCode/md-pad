# 테마 색의 출처

두 앱이 함께 읽는 색 테마입니다. `default.json`은 md-pad의 처음 색(GitHub의 밝은 색)이고, 나머지는 아래 프로젝트의 색 값을 md-pad의 색 이름으로 옮겼습니다. 어느 색을 어디에 쓸지는 md-pad가 정했습니다(제목은 각 테마의 무지개 차례).

- `tokyonight-*.json`: [folke/tokyonight.nvim](https://github.com/folke/tokyonight.nvim)의 `extras/lua/tokyonight_*.lua`. Apache License 2.0. Copyright (c) Folke Lemaitre.
- `catppuccin-*.json`: [catppuccin/palette](https://github.com/catppuccin/palette)의 `palette.json`. MIT License. Copyright (c) 2021 Catppuccin.

## 형식

```json
{ "id": "catppuccin-mocha", "name": "Catppuccin Mocha", "appearance": "dark", "colors": { "background": "#1e1e2e", "...": "..." } }
```

- `id`는 파일 이름과 같습니다. `appearance`는 `light`나 `dark`입니다.
- 색은 `#RRGGBB`이거나 투명도를 붙인 `#RRGGBBAA`입니다. 모든 테마가 같은 이름의 색을 다 가져야 합니다.
- 화면: `background`, `foreground`, `muted`(흐린 글), `border`, `panel`(사이드바·탭·상태 표시줄), `selection`, `cursor`, `search`, `searchCurrent`
- 편집기의 마크다운 색: `heading1`~`heading6`, `strong`, `emphasis`, `code`(인라인 코드·코드 블록), `link`, `url`, `marker`(목록·인용·체크박스 기호), `quote`
- 미리보기: `background`, `foreground`, `quote`(인용·각주), `border`, `codeBackground`, `link`
