#!/bin/zsh
# Builds Unified.app into ./build. Usage: scripts/build.sh [--install]
#   --install  copies the app to /Applications and relaunches it.
set -euo pipefail
cd "${0:A:h}/.."

swift build -c release --arch arm64
BIN=".build/release/Unified"
APP="build/Unified.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp "$BIN" "$APP/Contents/MacOS/Unified"
strip -x "$APP/Contents/MacOS/Unified"

# Sign with a stable identity so the Accessibility grant survives rebuilds.
# An ad-hoc signature changes every build and macOS then forgets the grant.
IDENTITY="${UNIFIED_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/ {print $2; exit}')}"
codesign --force --options runtime --sign "${IDENTITY:--}" "$APP"
echo "Signed with: ${IDENTITY:-ad-hoc}"
du -sh "$APP"

if [[ "${1:-}" == "--install" ]]; then
  pkill -x Unified 2>/dev/null || true
  rm -rf /Applications/Unified.app
  cp -R "$APP" /Applications/
  open /Applications/Unified.app
  echo "Installed to /Applications/Unified.app"
fi
