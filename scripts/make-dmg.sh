#!/bin/bash
# make-dmg.sh — packs PerfLimiter.app into a drag-to-Applications disk image.
# Usage: scripts/make-dmg.sh <path/to/PerfLimiter.app> <version> [output-dir]
set -euo pipefail

APP="${1:?path to PerfLimiter.app}"
VERSION="${2:?version, e.g. 1.0.1}"
OUT="${3:-.}"
NAME="PerfLimiter-$VERSION"
DMG="$OUT/$NAME.dmg"

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

ditto "$APP" "$STAGE/PerfLimiter.app"
ln -s /Applications "$STAGE/Applications"
cat > "$STAGE/If macOS blocks the app.txt" <<'EOF'
PerfLimiter is free and open source, but it is not notarized by Apple
(that needs a paid Apple Developer account). macOS therefore blocks it
the first time it opens.

1. Drag PerfLimiter into the Applications folder.
2. Open it. When macOS says it cannot be opened, click Done.
3. Open System Settings > Privacy & Security, scroll down,
   and click "Open Anyway" next to PerfLimiter. Confirm.

Or run this once in Terminal instead:

   xattr -dr com.apple.quarantine /Applications/PerfLimiter.app

Then click the gauge icon in the menu bar and choose Install Helper.
macOS asks for your administrator password once.

Source code and help: https://github.com/OpenIteration/PerfLimiter
EOF

mkdir -p "$OUT"
rm -f "$DMG"
hdiutil create -quiet -volname "PerfLimiter $VERSION" -srcfolder "$STAGE" \
  -fs HFS+ -format UDZO -imagekey zlib-level=9 -ov "$DMG"
codesign --force --sign - "$DMG"
hdiutil verify -quiet "$DMG"
echo "Built $DMG"
