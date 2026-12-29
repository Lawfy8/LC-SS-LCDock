#!/bin/bash
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SHARED_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
LOG="$SHARED_DIR/LCDock-build.log"
exec >"$LOG" 2>&1
echo "[LCDockBuild] started $(date)"
echo "[LCDockBuild] source=$SCRIPT_DIR shared=$SHARED_DIR"
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
if ! xcrun --sdk iphoneos --show-sdk-path; then
  echo "[LCDockBuild] iPhoneOS SDK missing"; open -R "$LOG"; exit 1
fi
cd "$SCRIPT_DIR" || exit 1
sh LCDock/Build/build-full.sh "$SHARED_DIR/LCDock.dylib"
STATUS=$?
if [ $STATUS -ne 0 ]; then
  echo "[LCDockBuild] FAILED status=$STATUS"; open -R "$LOG"; exit $STATUS
fi
codesign --force --sign - --timestamp=none "$SHARED_DIR/LCDock.dylib"
codesign --verify --verbose=2 "$SHARED_DIR/LCDock.dylib"
file "$SHARED_DIR/LCDock.dylib"
lipo -archs "$SHARED_DIR/LCDock.dylib"
otool -D "$SHARED_DIR/LCDock.dylib"
shasum -a 256 "$SHARED_DIR/LCDock.dylib" | tee "$SHARED_DIR/LCDock.sha256"
cp "$SHARED_DIR/LCDock.dylib" "$SHARED_DIR/LCDock.zip.source" 2>/dev/null || true
echo "[LCDockBuild] DONE"
open -R "$SHARED_DIR/LCDock.dylib"
