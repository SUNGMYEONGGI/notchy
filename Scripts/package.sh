#!/bin/bash
# Release 빌드를 .dmg로 묶고 SHA-256 체크섬을 만든다. 공증은 하지 않는다(ADR-007).
set -euo pipefail
cd "$(dirname "$0")/.."
xcodebuild -scheme MyNotch -configuration Release -destination 'platform=macOS' -derivedDataPath build/xcode.noindex build -quiet
app=build/xcode.noindex/Build/Products/Release/MyNotch.app
codesign --verify --strict "$app"
version=$(defaults read "$PWD/$app/Contents/Info" CFBundleShortVersionString)
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
ditto "$app" "$stage/MyNotch.app"
ln -s /Applications "$stage/Applications"
mkdir -p build/release
name="MyNotch-$version.dmg"
hdiutil create -volname MyNotch -srcfolder "$stage" -format UDZO -ov -quiet "build/release/$name"
hdiutil verify -quiet "build/release/$name"
(cd build/release && shasum -a 256 "$name" | tee "$name.sha256")
