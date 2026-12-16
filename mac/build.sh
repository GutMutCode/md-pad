#!/bin/zsh
# build/MdPad.app을 만든다. Xcode 없이 Command Line Tools만으로 된다.
set -euo pipefail
cd "${0:A:h}"

swift build -c release --product MdPad
# AI 에이전트가 글 폴더와 열린 편집기를 다루는 MCP 서버. 앱 안에 넣어 함께 설치한다.
swift build -c release --product MdPadMcp

app=build/MdPad.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
bin="$(swift build -c release --show-bin-path)"
cp "$bin/MdPad" "$app/Contents/MacOS/MdPad"
cp "$bin/MdPadMcp" "$app/Contents/MacOS/MdPadMcp"
# 색 테마는 Windows 앱과 함께 쓰는 spec/themes에서 가져온다.
mkdir -p "$app/Contents/Resources/themes"
cp ../spec/themes/*.json "$app/Contents/Resources/themes/"
# 글꼴(Maple Mono NF KR)은 Windows 앱과 같은 assets/fonts에서 가져와 설치하지 않고 쓴다.
mkdir -p "$app/Contents/Resources/fonts"
cp ../assets/fonts/*.ttf ../assets/fonts/OFL.txt "$app/Contents/Resources/fonts/"
cp Info.plist "$app/Contents/Info.plist"
# 아이콘은 assets/icon.svg에서 assets/make-icons.sh로 만든다.
cp MdPad.icns "$app/Contents/Resources/MdPad.icns"
# 혼자 쓸 때는 임시 서명으로 충분하다. 남에게 배포하려면 Developer ID 서명과 공증이 필요하다.
# 앱 안의 다른 실행 파일은 앱보다 먼저 서명해야 한다.
codesign --force --sign - "$app/Contents/MacOS/MdPadMcp"
codesign --force --sign - "$app"
echo "$PWD/$app"
