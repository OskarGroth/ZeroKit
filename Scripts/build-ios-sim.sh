#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SDK="$(xcrun --sdk iphonesimulator --show-sdk-path)"
OUT_DIR="$ROOT/.build/ios-sim"
APP="$OUT_DIR/ZeroKitIOSShowcase.app"
TARGET="arm64-apple-ios17.0-simulator"

mkdir -p "$OUT_DIR"

echo "=== 0. Precompiling multi-platform ZeroKit.metallib (macOS + iOS + iOS Simulator) ==="
"$ROOT/Scripts/compile-metallib.sh"

echo "=== 1. Compiling ZeroKitCore module for iOS Simulator ($TARGET) ==="
swiftc -O -whole-module-optimization -sdk "$SDK" -target "$TARGET" \
    -module-name ZeroKitCore -emit-module -emit-module-path "$OUT_DIR/ZeroKitCore.swiftmodule" \
    -parse-as-library -emit-object -o "$OUT_DIR/ZeroKitCore.o" \
    $(find "$ROOT/Sources/ZeroKitCore" -name '*.swift' | sort)

echo "=== 2. Compiling ZeroKitIOS module for iOS Simulator ==="
swiftc -O -whole-module-optimization -sdk "$SDK" -target "$TARGET" -I "$OUT_DIR" \
    -module-name ZeroKitIOS -emit-module -emit-module-path "$OUT_DIR/ZeroKitIOS.swiftmodule" \
    -parse-as-library -emit-object -o "$OUT_DIR/ZeroKitIOS.o" \
    $(find "$ROOT/Sources/ZeroKitIOS" -name '*.swift' | sort)

echo "=== 2b. Compiling ZeroKitUI module for iOS Simulator ==="
swiftc -O -whole-module-optimization -sdk "$SDK" -target "$TARGET" -I "$OUT_DIR" \
    -module-name ZeroKitUI -emit-module -emit-module-path "$OUT_DIR/ZeroKitUI.swiftmodule" \
    -parse-as-library -emit-object -o "$OUT_DIR/ZeroKitUI.o" \
    $(find "$ROOT/Sources/ZeroKitUI" -name '*.swift' | sort)

echo "=== 2c. Compiling ZeroKitAutomation module for iOS Simulator ==="
swiftc -O -whole-module-optimization -sdk "$SDK" -target "$TARGET" -I "$OUT_DIR" \
    -module-name ZeroKitAutomation -emit-module -emit-module-path "$OUT_DIR/ZeroKitAutomation.swiftmodule" \
    -parse-as-library -emit-object -o "$OUT_DIR/ZeroKitAutomation.o" \
    $(find "$ROOT/Sources/ZeroKitAutomation" -name '*.swift' | sort)

echo "=== 3. Compiling & linking ZeroKitIOSShowcase.app ==="
rm -rf "$APP"
mkdir -p "$APP/Photos"
SDKROOT="$SDK" swiftc -O -sdk "$SDK" -target "$TARGET" -I "$OUT_DIR" \
    -parse-as-library \
    "$ROOT/Sources/ZeroKitShowcase/TimeMachine/AppleUIEra.swift" \
    "$ROOT/Sources/ZeroKitShowcase/ShowcaseUIHelpers.swift" \
    "$ROOT/Sources/ZeroKitShowcase/Shaders/ShowcaseShaders.swift" \
    "$ROOT/Sources/ZeroKitShowcase/Shaders/ShowcaseCompiledShaders.swift" \
    "$ROOT/Sources/ZeroKitShowcase/Labs/DoubleScrollAxis.swift" \
    "$ROOT/Sources/ZeroKitShowcase/Labs/MarkdownStreamingSplitter.swift" \
    "$ROOT/Sources/ZeroKitShowcase/Labs/StagePerspective3D.swift" \
    "$ROOT/Sources/ZeroKitShowcase/Labs/Calendar36kRecipe.swift" \
    "$ROOT/Sources/ZeroKitShowcase/Labs/Markdown100MBRecipe.swift" \
    "$ROOT/Sources/ZeroKitShowcase/Labs/StreamingTranscriptRecipe.swift" \
    "$ROOT/Sources/ZeroKitBlocks/InfiniteCanvasWhiteboardBlueprint.swift" \
    "$ROOT/Sources/ZeroKitBlocks/MaterialStudioBlueprint.swift" \
    "$ROOT/Sources/ZeroKitBlocks/StampStudioBlueprint.swift" \
    "$ROOT/Sources/ZeroKitBlocks/BehaviorsSkinProofBlueprint.swift" \
    "$ROOT/Sources/ZeroKitBlocks/KanbanBoardBlueprint.swift" \
    "$ROOT/Sources/ZeroKitBlocks/TradingChartBlueprint.swift" \
    "$ROOT/Examples/iOSShowcase/ZeroKitIOSShowcaseApp.swift" \
    "$OUT_DIR/ZeroKitCore.o" "$OUT_DIR/ZeroKitIOS.o" "$OUT_DIR/ZeroKitUI.o" "$OUT_DIR/ZeroKitAutomation.o" \
    -framework UIKit -framework Metal -framework QuartzCore -framework CoreText \
    -framework CoreGraphics -framework ImageIO -framework CoreVideo -framework AVFoundation -framework IOSurface -framework SwiftUI -framework CoreMotion \
    -o "$APP/ZeroKitIOSShowcase"

cp -R "$ROOT/Sources/ZeroKitShowcase/Resources/Photos/"* "$APP/Photos/"
mkdir -p "$APP/EraIcons"
for yr in 1984 1997 2001 2007 2014 2026; do
    cp "$ROOT/Sources/ZeroKitShowcase/Resources/EraIcons/era_${yr}_zerokit.png" "$APP/EraIcons/"
done
if [ -f "$ROOT/Examples/iOSShowcase/AppIcon.png" ]; then
    cp "$ROOT/Examples/iOSShowcase/AppIcon.png" "$APP/AppIcon.png"
    sips -z 180 180 "$ROOT/Examples/iOSShowcase/AppIcon.png" --out "$APP/AppIcon60x60@3x.png" >/dev/null
    sips -z 120 120 "$ROOT/Examples/iOSShowcase/AppIcon.png" --out "$APP/AppIcon60x60@2x.png" >/dev/null
fi

cat > "$APP/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>ZeroKitIOSShowcase</string>
    <key>CFBundleIcons</key>
    <dict>
        <key>CFBundlePrimaryIcon</key>
        <dict>
            <key>CFBundleIconFiles</key>
            <array>
                <string>AppIcon60x60</string>
                <string>AppIcon</string>
            </array>
        </dict>
    </dict>
    <key>CFBundleIdentifier</key>
    <string>dev.zerokit.ios.showcase</string>
    <key>CFBundleName</key>
    <string>ZeroKit iOS</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSRequiresIPhoneOS</key>
    <true/>
    <key>CADisableMinimumFrameDurationOnPhone</key>
    <true/>
    <key>UILaunchScreen</key>
    <dict/>
    <key>UIApplicationSceneManifest</key>
    <dict>
        <key>UIApplicationSupportsMultipleScenes</key>
        <false/>
    </dict>
    <key>UIRequiredDeviceCapabilities</key>
    <array><string>arm64</string></array>
    <key>UISupportedInterfaceOrientations</key>
    <array>
        <string>UIInterfaceOrientationPortrait</string>
        <string>UIInterfaceOrientationLandscapeLeft</string>
        <string>UIInterfaceOrientationLandscapeRight</string>
    </array>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP"
echo "Built: $APP"

if [[ "${1:-}" != "--no-launch" ]] && xcrun simctl list devices booted | grep -q "(Booted)"; then
    echo "=== 4. Installing & launching on booted iOS Simulator ==="
    xcrun simctl terminate booted dev.zerokit.ios.showcase 2>/dev/null || true
    xcrun simctl install booted "$APP"
    xcrun simctl launch booted dev.zerokit.ios.showcase
fi
