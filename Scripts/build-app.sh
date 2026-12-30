#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/ZeroKitShowcase.app"
SDK_VER="$(xcrun --sdk macosx --show-sdk-version 2>/dev/null || echo 15.0)"

# Preflight checks for clean-clone packaging prerequisites
if ! command -v python3 >/dev/null 2>&1; then
    echo "Error: python3 is required to package ZeroKitShowcase.app (used by Scripts/compile-metallib.sh)." >&2
    exit 1
fi
if ! xcrun -sdk macosx --find metal >/dev/null 2>&1 || ! xcrun -sdk macosx --find metallib >/dev/null 2>&1; then
    echo "Error: Xcode Metal toolchain (metal/metallib) is required. Install Xcode or run 'xcodebuild -downloadComponent MetalToolchain'." >&2
    exit 1
fi

echo "=== 1. Compiling precompiled ZeroKit.metallib ==="
"$ROOT/Scripts/compile-metallib.sh"

echo "=== 2. Building ZeroKitShowcase (Release) ==="
swift build -c release --package-path "$ROOT"

echo "=== 3. Building MarkdownBench standalone helpers (Release) ==="
swift build -c release --package-path "$ROOT/Benchmarks/MarkdownBench"

echo "=== 4. Packaging ZeroKitShowcase.app (SDK $SDK_VER) ==="
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Helpers"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>ZeroKitShowcase</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>dev.zerokit.showcase</string>
    <key>CFBundleName</key>
    <string>ZeroKit Showcase</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>2.0.1</string>
    <key>CFBundleVersion</key>
    <string>5</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

cp "$ROOT/.build/release/ZeroKitShowcase" "$APP/Contents/MacOS/ZeroKitShowcase"
# Stamp host SDK version so macOS 26/27 SwiftUI comparison twins opt into native macOS 26/27 controls
if command -v vtool >/dev/null 2>&1; then
    vtool -set-build-version macos 14.0 "$SDK_VER" -replace \
        -output "$APP/Contents/MacOS/ZeroKitShowcase" \
        "$APP/Contents/MacOS/ZeroKitShowcase"
fi

# Bundle AppIcon + SwiftPM resources
if [ -f "$ROOT/Sources/ZeroKitShowcase/Resources/AppIcon.icns" ]; then
    cp "$ROOT/Sources/ZeroKitShowcase/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi
rm -rf "$APP/Contents/Resources/ZeroKit_ZeroKitShowcaseKit.bundle"
cp -R "$ROOT/.build/release/ZeroKit_ZeroKitShowcaseKit.bundle" "$APP/Contents/Resources/"

# Bundle standalone benchmark helpers
BENCH_BIN="$ROOT/Benchmarks/MarkdownBench/.build/release"
for bin in BenchZeroKit BenchAppKit BenchSwiftUI BenchGenFixtures; do
    if [ -x "$BENCH_BIN/$bin" ]; then
        cp "$BENCH_BIN/$bin" "$APP/Contents/Helpers/$bin"
        codesign --force --sign - "$APP/Contents/Helpers/$bin"
    fi
done

codesign --force --sign - "$APP"
echo "Built & signed: $APP"
