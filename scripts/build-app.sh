#!/bin/bash
# Builds PerfLimiter.app into ./build with Swift Package Manager (works with the Command Line
# Tools alone; with Xcode installed `xcodebuild -scheme PerfLimiter-Package` builds the same sources).
# Usage: scripts/build-app.sh [--install]   (--install copies the app to /Applications)
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$PWD
swift build -c release --product PerfLimiter
swift build -c release --product com.perflimiter.helper
swift build -c release --product plctl
swift build -c release --product plbench
BIN=$(swift build -c release --show-bin-path)
APP=build/PerfLimiter.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Library/LaunchServices"
cp "$BIN/PerfLimiter" "$APP/Contents/MacOS/PerfLimiter"
cp "$BIN/plctl" "$APP/Contents/MacOS/plctl"
cp "$BIN/com.perflimiter.helper" "$APP/Contents/Library/LaunchServices/com.perflimiter.helper"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/com.perflimiter.helper.plist Resources/install-helper.sh Resources/uninstall.sh "$APP/Contents/Resources/"
# Buy me a beer: the owner's wallet list and original QR pictures (checked again at runtime).
cp -R Resources/donate "$APP/Contents/Resources/donate"
cp "$BIN/plbench" build/plbench

# Icon
if [ ! -f build/AppIcon.icns ]; then
  T=$(mktemp -d)
  swift scripts/make-icon.swift "$T/icon.png"
  mkdir "$T/AppIcon.iconset"
  for s in 16 32 128 256 512; do
    sips -z $s $s "$T/icon.png" --out "$T/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null
    sips -z $((s*2)) $((s*2)) "$T/icon.png" --out "$T/AppIcon.iconset/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$T/AppIcon.iconset" -o build/AppIcon.icns
  rm -rf "$T"
fi
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# Ad-hoc signatures. The helper only accepts XPC clients signed with these identifiers.
codesign --force --sign - --identifier com.perflimiter.helper "$APP/Contents/Library/LaunchServices/com.perflimiter.helper"
codesign --force --sign - --identifier com.perflimiter.plctl "$APP/Contents/MacOS/plctl"
codesign --force --sign - --identifier com.perflimiter.app "$APP"
codesign --verify --strict "$APP" && echo "Built $ROOT/$APP"

if [ "${1:-}" = "--install" ]; then
  pkill -x PerfLimiter 2>/dev/null && sleep 1 || true
  rm -rf /Applications/PerfLimiter.app
  cp -R "$APP" /Applications/PerfLimiter.app
  echo "Installed /Applications/PerfLimiter.app"
fi
