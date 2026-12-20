#!/bin/bash
# Builds build/VWallpaper.app. Pass --install to copy it to /Applications and open it.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release
APP=build/VWallpaper.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/VWallpaper" "$APP/Contents/MacOS/"
cp Info.plist "$APP/Contents/"
cp -R Resources/*.lproj "$APP/Contents/Resources/"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"

# Ad-hoc signature: enough to run locally and to register the login item.
codesign --force --sign - "$APP"
echo "Built $APP"

if [ "${1:-}" = "--install" ]; then
  pkill -x VWallpaper || true
  rm -rf /Applications/VWallpaper.app
  cp -R "$APP" /Applications/
  open /Applications/VWallpaper.app
  echo "Installed /Applications/VWallpaper.app"
fi
