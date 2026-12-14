#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "$ROOT_DIR/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build"
APP_DIR="$BUILD_DIR/OBS 4K Cam.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
TEST_BIN="$BUILD_DIR/MacCompanionTests"
DMG_STAGE="$BUILD_DIR/dmg_stage"
DMG_PRIMARY="$BUILD_DIR/OBS-4K-Cam-macOS.dmg"
DMG_VERSIONED="$BUILD_DIR/OBS-4K-Cam-v4.0.0-macOS.dmg"

mkdir -p "$BUILD_DIR"

echo "==> Typechecking CoreMediaIO Virtual Camera Extension..."
swiftc -parse-as-library -typecheck \
  -target arm64-apple-macos13.0 \
  -swift-version 5 \
  -framework AppKit \
  -framework CoreMediaIO \
  -framework CoreVideo \
  -framework CoreMedia \
  -framework SystemExtensions \
  "$ROOT_DIR/VirtualCameraExtension/SharedFrameBridge.swift" \
  "$ROOT_DIR/VirtualCameraExtension/DirectSRTCameraProvider.swift" \
  "$ROOT_DIR/VirtualCameraExtension/ExtensionManager.swift"

echo "==> Running macOS Studio unit tests..."
swiftc -O -parse-as-library \
  -target arm64-apple-macos13.0 \
  -swift-version 5 \
  -framework AppKit \
  -framework CryptoKit \
  -framework SystemExtensions \
  "$ROOT_DIR/Sources/CoreLogic.swift" \
  "$ROOT_DIR/Sources/CameraRegistry.swift" \
  "$ROOT_DIR/Sources/UdpDiscoveryResponder.swift" \
  "$ROOT_DIR/Sources/ObsWebSocketClient.swift" \
  "$ROOT_DIR/VirtualCameraExtension/SharedFrameBridge.swift" \
  "$ROOT_DIR/VirtualCameraExtension/ExtensionManager.swift" \
  "$ROOT_DIR/Sources/SrtVideoPreviewEngine.swift" \
  "$ROOT_DIR/Tests/MacCompanionTests.swift" \
  -o "$TEST_BIN"
"$TEST_BIN"

echo "==> Building OBS 4K Cam.app (v4.0.0 Zero-Install Studio)..."
rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
cp "$ROOT_DIR/Info.plist" "$CONTENTS_DIR/Info.plist"
cp -R "$REPO_DIR/web" "$RESOURCES_DIR/web"

swiftc -O -parse-as-library \
  -target arm64-apple-macos13.0 \
  -swift-version 5 \
  -framework AppKit \
  -framework Charts \
  -framework SwiftUI \
  -framework CoreImage \
  -framework CryptoKit \
  -framework Security \
  -framework SystemExtensions \
  -framework UniformTypeIdentifiers \
  -framework WebKit \
  "$ROOT_DIR/Sources/KeychainStore.swift" \
  "$ROOT_DIR/Sources/CoreLogic.swift" \
  "$ROOT_DIR/Sources/CameraRegistry.swift" \
  "$ROOT_DIR/Sources/UdpDiscoveryResponder.swift" \
  "$ROOT_DIR/Sources/ObsWebSocketClient.swift" \
  "$ROOT_DIR/VirtualCameraExtension/SharedFrameBridge.swift" \
  "$ROOT_DIR/VirtualCameraExtension/ExtensionManager.swift" \
  "$ROOT_DIR/Sources/SrtVideoPreviewEngine.swift" \
  "$ROOT_DIR/Sources/UniversalPairingManager.swift" \
  "$ROOT_DIR/Sources/WebRtcPreviewView.swift" \
  "$ROOT_DIR/Sources/DesignSystem.swift" \
  "$ROOT_DIR/Sources/StudioNavigationViews.swift" \
  "$ROOT_DIR/Sources/ObsCamMacApp.swift" \
  -o "$MACOS_DIR/OBS4KCam"

echo "==> Signing and verifying app bundle..."
codesign --force --deep --sign - "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"

echo "==> Packaging DMG..."
rm -rf "$DMG_STAGE" "$DMG_PRIMARY" "$DMG_VERSIONED"
mkdir -p "$DMG_STAGE"
cp -R "$APP_DIR" "$DMG_STAGE/"
ln -s /Applications "$DMG_STAGE/Applications"
hdiutil create -volname "OBS 4K Cam v4.0.0" -srcfolder "$DMG_STAGE" -ov -format UDZO "$DMG_PRIMARY"
rm -rf "$DMG_STAGE"
cp "$DMG_PRIMARY" "$DMG_VERSIONED"

(cd "$BUILD_DIR" && shasum -a 256 "OBS-4K-Cam-macOS.dmg" "OBS-4K-Cam-v4.0.0-macOS.dmg" > "SHA256SUMS.txt")
echo "Built & verified: $APP_DIR"
echo "DMG ready: $DMG_PRIMARY"
