#!/bin/bash
# Release로 빌드해 /Applications에 설치한다. 실행 중이면 멈추고 알려 준다.
set -euo pipefail
cd "$(dirname "$0")/.."
app=/Applications/MyNotch.app
if pgrep -f "/MyNotch.app/Contents/MacOS/MyNotch" >/dev/null; then echo "MyNotch가 실행 중입니다. 메뉴 막대에서 종료한 뒤 다시 실행해 주세요"; exit 1; fi
xcodebuild -scheme MyNotch -configuration Release -destination 'platform=macOS' -derivedDataPath build build -quiet
built=build/Build/Products/Release/MyNotch.app
codesign --verify --strict "$built"
if [ -e "$app" ]; then
    id=$(defaults read "$app/Contents/Info" CFBundleIdentifier)
    [ "$id" = io.github.sungmyeonggi.MyNotch ] || { echo "$app은 다른 앱이라 바꾸지 않았습니다"; exit 1; }
    rm -rf "$app"
fi
ditto "$built" "$app"
codesign --verify --strict "$app"
echo "설치했습니다: $app"
