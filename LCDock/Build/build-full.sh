#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
OUT=${1:-"$ROOT/dist/LCDock.dylib"}
BUILD_DIR="$ROOT/build/lcdock-full"

BRIDGING_HEADER="$ROOT/LCDock/Bridge/LCDockSwift-Bridging.h"
SWIFT_MAIN="$ROOT/LCDock/Main.swift"
ORBIT_BRIDGE="$ROOT/LCDock/Bridge/LCDockOrbitBridge.m"

fail() {
    printf '[build-full] ERROR: %s\n' "$*" >&2
    exit 1
}

[ -f "$BRIDGING_HEADER" ] || fail "missing Objective-C bridging header: $BRIDGING_HEADER"
[ -f "$SWIFT_MAIN" ] || fail "missing Swift entry source: $SWIFT_MAIN"
[ -f "$ORBIT_BRIDGE" ] || fail "missing Objective-C Orbit bridge: $ORBIT_BRIDGE"

SDK=$(xcrun --sdk iphoneos --show-sdk-path)
rm -rf "$BUILD_DIR"
mkdir -p "$BUILD_DIR" "$(dirname -- "$OUT")"

for src in \
    "$ROOT/LCOrbit/Core/LCOrbitCore.m" \
    "$ROOT/LCOrbit/Core/LCOrbitOverlayManager.m" \
    "$ROOT/LCOrbit/Core/LCOrbitEventBus.m" \
    "$ROOT/LCOrbit/Core/LCOrbitMultitask.m" \
    "$ROOT/LCOrbit/Core/LCOrbitMultitaskUI.m" \
    "$ROOT/LCOrbit/Core/LCOrbitHost.m" \
    "$ROOT/LCOrbit/Core/LCOrbitStorage.m" \
    "$ROOT/LCOrbit/Core/LCOrbitLog.m" \
    "$ROOT/LCOrbit/Core/LCOrbitGuestUIKitDiagnostics.m" \
    "$ROOT/LCOrbit/Core/LCOrbitTaskSwitcher.m" \
    "$ROOT/LCOrbit/Core/LCOrbitGuestService.m" \
    "$ROOT/LCDock/Bridge/LCDockEntry.m" \
    "$ROOT/LCDock/Bridge/LCDockPluginEntry.m" \
    "$ROOT/LCDock/Bridge/LCDockOrbitBridge.m"
do
    [ -f "$src" ] || fail "missing Objective-C source: $src"
    obj="$BUILD_DIR/$(basename "$src" .m).o"
    xcrun clang \
        -arch arm64 \
        -isysroot "$SDK" \
        -miphoneos-version-min=16.0 \
        -fobjc-arc \
        -O2 \
        -c "$src" \
        -o "$obj"
done

set -- "$BUILD_DIR"/*.o
for src in "$ROOT"/LCDock/UI/*.swift; do
    [ -f "$src" ] || fail "no SwiftUI sources found under $ROOT/LCDock/UI"
    set -- "$@" "$src"
done
set -- "$@" "$SWIFT_MAIN"

xcrun swiftc \
    -target arm64-apple-ios16.0 \
    -sdk "$SDK" \
    -swift-version 5 \
    -O \
    -emit-library \
    -module-name LCDockPlugin \
    -import-objc-header "$BRIDGING_HEADER" \
    -Xlinker -install_name -Xlinker @rpath/LCDock.dylib \
    -Xlinker -undefined -Xlinker dynamic_lookup \
    -framework Foundation \
    -framework UIKit \
    -framework SwiftUI \
    -framework Combine \
    -framework UniformTypeIdentifiers \
    "$@" \
    -o "$OUT"

file "$OUT"
xcrun lipo -archs "$OUT"
xcrun otool -D "$OUT" | tail -n +2
