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
