#!/bin/bash
# Builds build/VWallpaper.dmg for Apple silicon and Intel, to attach to a GitHub release.
set -euo pipefail
cd "$(dirname "$0")/.."

./build.sh
APP=build/VWallpaper.app
for arch in arm64 x86_64; do swift build -c release --triple "$arch-apple-macosx26.0" --scratch-path ".build/$arch"; done
lipo -create -output "$APP/Contents/MacOS/VWallpaper" .build/arm64/release/VWallpaper .build/x86_64/release/VWallpaper
codesign --force --sign - "$APP"

STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname VWallpaper -srcfolder "$STAGE" -format UDZO -ov build/VWallpaper.dmg >/dev/null
echo "Built build/VWallpaper.dmg"
