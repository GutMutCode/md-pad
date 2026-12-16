#!/bin/zsh
# 빌드해서 ~/Applications/MdPad.app으로 설치한다. 빌드가 실패하면 설치된 앱은 그대로다.
set -euo pipefail
cd "${0:A:h}"

./build.sh
target="$HOME/Applications/MdPad.app"
mkdir -p "$HOME/Applications"
rm -rf "$target.new"
cp -R build/MdPad.app "$target.new"
rm -rf "$target"
mv "$target.new" "$target"

# Finder와 '다음으로 열기' 메뉴가 새 앱을 알도록 등록한다.
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$target"
echo "설치했습니다: $target"

# MCP 서버(앱 안의 MdPadMcp)를 Antigravity에 플러그인으로 이어 준다. Antigravity를 쓰지 않으면(~/.gemini/config가 없으면) 건너뛴다.
# 다른 에이전트는 이 실행 파일을 표준 입출력 MCP 서버로 등록하면 된다(README).
mcp="$target/Contents/MacOS/MdPadMcp"
if [[ -d "$HOME/.gemini/config" ]]; then
    plugin="$HOME/.gemini/config/plugins/mdpad"
    mkdir -p "$plugin"
    cp -R ../plugin/. "$plugin/"
    printf '{\n  "mcpServers": {\n    "mcp": {\n      "command": "%s"\n    }\n  }\n}\n' "$mcp" > "$plugin/mcp_config.json"
    echo "Antigravity 플러그인을 설치했습니다: $plugin"
fi
echo "MCP 서버: $mcp"
