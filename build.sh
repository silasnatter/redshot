#!/bin/bash
# Builds Redshot.app into ./build. Usage: ./build.sh [install]
#   install  – also copies the app to /Applications and launches it
set -euo pipefail
cd "$(dirname "$0")"

APP=build/Redshot.app
swift build -c release

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Redshot "$APP/Contents/MacOS/Redshot"
cp Resources/Info.plist "$APP/Contents/Info.plist"

# App icon
ICONSET=build/AppIcon.iconset
if [ ! -f build/AppIcon.icns ] || [ scripts/make-icon.swift -nt build/AppIcon.icns ]; then
  rm -rf "$ICONSET" && mkdir -p "$ICONSET"
  swift scripts/make-icon.swift build/icon-1024.png
  for s in 16 32 128 256 512; do
    sips -z $s $s build/icon-1024.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
    sips -z $((s*2)) $((s*2)) build/icon-1024.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# Use a real signing identity if one exists (keeps the Screen Recording permission across rebuilds),
# otherwise sign ad-hoc.
IDENTITY="${REDSHOT_SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Redshot|Apple Development|Developer ID/ {print $2; exit}')}"
codesign --force --deep --options runtime --sign "${IDENTITY:--}" --identifier app.redshot.Redshot "$APP"
echo "Built $APP (signed with: ${IDENTITY:-ad-hoc})"

if [ "${1:-}" = "install" ]; then
  pkill -x Redshot 2>/dev/null || true
  rm -rf /Applications/Redshot.app
  cp -R "$APP" /Applications/
  open /Applications/Redshot.app
  echo "Installed to /Applications/Redshot.app"
fi
