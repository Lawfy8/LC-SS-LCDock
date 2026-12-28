#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
OUT=${1:-"$ROOT/dist/LCDock.dylib"}
SDK=$(xcrun --sdk iphoneos --show-sdk-path)
mkdir -p "$(dirname "$OUT")"
xcrun clang -arch arm64 -isysroot "$SDK" -miphoneos-version-min=16.0 -fobjc-arc -O2 \
  -dynamiclib -framework Foundation -framework UIKit -framework QuartzCore -framework CoreGraphics \
  -install_name '@rpath/LCDock.dylib' \
  "$ROOT/LCOrbit/Core/LCOrbitMultitask.m" \
  "$ROOT/LCOrbit/Core/LCOrbitMultitaskUI.m" \
  "$ROOT/LCOrbit/Core/LCOrbitHost.m" \
  "$ROOT/LCOrbit/Core/LCOrbitStorage.m" \
  "$ROOT/LCOrbit/Core/LCOrbitLog.m" \
  "$ROOT/LCOrbit/Core/LCOrbitGuestUIKitDiagnostics.m" \
  "$ROOT/LCOrbit/Core/LCOrbitTaskSwitcher.m" \
  "$ROOT/LCOrbit/Core/LCOrbitGuestService.m" \
  "$ROOT/LCDock/Bridge/LCDockEntry.m" \
  -o "$OUT"
file "$OUT"
xcrun lipo -archs "$OUT"
xcrun otool -D "$OUT" | tail -n +2
