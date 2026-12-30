#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PROJ="$ROOT/Examples/iOSShowcase/ZeroKitIOSShowcase.xcodeproj"
ARCHIVE="$ROOT/.build/ZeroKitIOSShowcase.xcarchive"
EXPORT_DIR="$ROOT/.build/ios-testflight-export"
BUNDLE_ID="${BUNDLE_ID:-com.cindori.zerokit.showcase}"
TEAM_ID="${TEAM_ID:-ZQK6SX26CE}"
VERSION="${VERSION:-2.0.1}"
BUILD_NUM="${BUILD_NUM:-2}"

echo "=== 1. Precompiling multi-platform ZeroKit.metallib (macOS + iOS + iOS-Sim) ==="
"$ROOT/Scripts/compile-metallib.sh"

echo "=== 2. Archiving ZeroKitIOSShowcase for iphoneos arm64 (bundle=$BUNDLE_ID team=$TEAM_ID) ==="
rm -rf "$ARCHIVE" "$EXPORT_DIR"
xcodebuild archive \
    -project "$PROJ" \
    -scheme ZeroKitIOSShowcase \
    -configuration Release \
    -destination "generic/platform=iOS" \
    -archivePath "$ARCHIVE" \
    DEVELOPMENT_TEAM="$TEAM_ID" \
    PRODUCT_BUNDLE_IDENTIFIER="$BUNDLE_ID" \
    MARKETING_VERSION="$VERSION" \
    CURRENT_PROJECT_VERSION="$BUILD_NUM" \
    -allowProvisioningUpdates

APP_BIN="$ARCHIVE/Products/Applications/ZeroKitIOSShowcase.app/ZeroKitIOSShowcase"
echo "=== 3. Static Private-API & Privacy Manifest Audit ==="
PRIVATE_API_PATTERN="^(CABackdropLayer|CAFilter|_UI|_NS.*Private|NSCTFontUIUsageAttribute|CTFont(Monospaced|Serif|Rounded)Usage)"
if strings "$APP_BIN" | grep -E "$PRIVATE_API_PATTERN" >/dev/null 2>&1; then
    echo "[FAIL] Private Apple API symbol string detected in iOS binary:" >&2
    strings "$APP_BIN" | grep -E "$PRIVATE_API_PATTERN" | head -n 20 >&2
    exit 1
else
    echo "[PASS] Zero private UIKit/QuartzCore/CoreText class strings in binary"
fi
if [ -f "$ARCHIVE/Products/Applications/ZeroKitIOSShowcase.app/PrivacyInfo.xcprivacy" ]; then
    echo "[PASS] PrivacyInfo.xcprivacy bundled in app root"
else
    echo "[FAIL] Missing PrivacyInfo.xcprivacy!" >&2
    exit 1
fi
if [ -f "$ARCHIVE/Products/Applications/ZeroKitIOSShowcase.app/Assets.car" ]; then
    echo "[PASS] Compiled Assets.car (AppIcon) bundled"
else
    echo "[FAIL] Missing Assets.car!" >&2
    exit 1
fi

echo "Archive ready: $ARCHIVE"

if [[ "${1:-}" == "--upload" ]]; then
    echo "=== 4. Uploading archive to App Store Connect / TestFlight ==="
    xcodebuild -exportArchive \
        -archivePath "$ARCHIVE" \
        -exportOptionsPlist "$ROOT/Examples/iOSShowcase/ExportOptions.plist" \
        -exportPath "$EXPORT_DIR" \
        -allowProvisioningUpdates
    echo "Uploaded to App Store Connect / TestFlight!"
else
    echo "Run with --upload to export & upload straight to TestFlight:"
    echo "  ./Scripts/build-ios-testflight.sh --upload"
fi
