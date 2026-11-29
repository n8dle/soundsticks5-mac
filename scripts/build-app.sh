#!/bin/bash
# Builds dist/SoundSticks.app (release, Apple silicon). Usage: scripts/build-app.sh [--install]
set -euo pipefail
cd "$(dirname "$0")/.."
# SwiftPM stamps the deployment target (14.0) as the SDK version, which makes macOS 26 run the app in
# compatibility mode with pre-Liquid Glass controls. Record the real SDK version instead.
SDK_VERSION=$(xcrun --sdk macosx --show-sdk-version)
swift build -c release --arch arm64 -Xlinker -platform_version -Xlinker macos -Xlinker 14.0 -Xlinker "$SDK_VERSION"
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
