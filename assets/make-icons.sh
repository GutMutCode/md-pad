#!/bin/zsh
# assets/icon.svg로 macOS 아이콘(mac/MdPad.icns)과 Windows 아이콘(assets/MdPad.ico)을 만든다.
# macOS에서 돌리며 rsvg-convert와 ImageMagick이 필요하다(brew install librsvg imagemagick). 만든 파일은 저장소에 넣어 두므로 빌드할 때는 필요 없다.
set -euo pipefail
cd "${0:A:h}"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

mkdir "$work/MdPad.iconset"
for size in 16 32 128 256 512; do
  rsvg-convert -w $size -h $size icon.svg -o "$work/MdPad.iconset/icon_${size}x${size}.png"
  rsvg-convert -w $((size * 2)) -h $((size * 2)) icon.svg -o "$work/MdPad.iconset/icon_${size}x${size}@2x.png"
done
iconutil -c icns "$work/MdPad.iconset" -o ../mac/MdPad.icns

# Windows 아이콘은 macOS처럼 둘레를 비워 두지 않고 둥근 사각형을 거의 꽉 채운다. 작은 크기에서 글자가 덜 뭉개진다.
rsvg-convert -w 1024 -h 1024 icon.svg -o "$work/full.png"
magick "$work/full.png" -crop 856x856+84+84 +repage -define icon:auto-resize=256,64,48,32,24,16 MdPad.ico
echo "$PWD/../mac/MdPad.icns"
echo "$PWD/MdPad.ico"
