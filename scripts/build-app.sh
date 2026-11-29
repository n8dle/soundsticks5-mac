#!/bin/bash
# Builds dist/SoundSticks.app (release, Apple silicon). Usage: scripts/build-app.sh [--install]
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --arch arm64
APP=dist/SoundSticks.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release --arch arm64 --show-bin-path)/SoundSticks" "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"
codesign --force --sign - "$APP"
echo "Built $APP"
if [ "${1:-}" = "--install" ]; then
  pkill -x SoundSticks || true
  rm -rf /Applications/SoundSticks.app
  cp -R "$APP" /Applications/
  echo "Installed to /Applications/SoundSticks.app"
fi
