#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="$ROOT_DIR/build"
APP_DIR="$BUILD_DIR/OBS 4K Cam.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
TEST_BIN="$BUILD_DIR/MacCompanionTests"
DMG_STAGE="$BUILD_DIR/dmg_stage"
DMG_PATH="$BUILD_DIR/OBS-4K-Cam-v3.0.0-macOS.dmg"

mkdir -p "$BUILD_DIR"

echo "==> Running macOS Studio unit tests..."
swiftc -O -parse-as-library \
  -target arm64-apple-macos13.0 \
  -swift-version 5 \
  -framework AppKit \
  -framework CryptoKit \
  "$ROOT_DIR/Sources/CoreLogic.swift" \
  "$ROOT_DIR/Sources/CameraRegistry.swift" \
  "$ROOT_DIR/Sources/UdpDiscoveryResponder.swift" \
  "$ROOT_DIR/Sources/ObsWebSocketClient.swift" \
  "$ROOT_DIR/Sources/SrtVideoPreviewEngine.swift" \
  "$ROOT_DIR/Tests/MacCompanionTests.swift" \
  -o "$TEST_BIN"
"$TEST_BIN"

echo "==> Building OBS 4K Cam.app (v3.0.0 Studio)..."
rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR"
cp "$ROOT_DIR/Info.plist" "$CONTENTS_DIR/Info.plist"

swiftc -O -parse-as-library \
  -target arm64-apple-macos13.0 \
  -swift-version 5 \
  -framework AppKit \
  -framework Charts \
  -framework SwiftUI \
  -framework CoreImage \
  -framework CryptoKit \
  -framework Security \
  "$ROOT_DIR/Sources/KeychainStore.swift" \
  "$ROOT_DIR/Sources/CoreLogic.swift" \
  "$ROOT_DIR/Sources/CameraRegistry.swift" \
  "$ROOT_DIR/Sources/UdpDiscoveryResponder.swift" \
  "$ROOT_DIR/Sources/ObsWebSocketClient.swift" \
  "$ROOT_DIR/Sources/SrtVideoPreviewEngine.swift" \
  "$ROOT_DIR/Sources/StudioViews.swift" \
  "$ROOT_DIR/Sources/ObsCamMacApp.swift" \
  -o "$MACOS_DIR/OBS4KCam"

echo "==> Signing and verifying app bundle..."
codesign --force --deep --sign - "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"

echo "==> Packaging DMG..."
rm -rf "$DMG_STAGE" "$DMG_PATH"
mkdir -p "$DMG_STAGE"
cp -R "$APP_DIR" "$DMG_STAGE/"
ln -s /Applications "$DMG_STAGE/Applications"
hdiutil create -volname "OBS 4K Cam v3.0.0" -srcfolder "$DMG_STAGE" -ov -format UDZO "$DMG_PATH"
rm -rf "$DMG_STAGE"

(cd "$BUILD_DIR" && shasum -a 256 "OBS-4K-Cam-v3.0.0-macOS.dmg" > "SHA256SUMS.txt")
echo "Built & verified: $APP_DIR"
echo "DMG ready: $DMG_PATH"
