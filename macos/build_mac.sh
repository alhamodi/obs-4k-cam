#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_DIR="$ROOT_DIR/build/OBS 4K Cam.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR"
cp "$ROOT_DIR/Info.plist" "$CONTENTS_DIR/Info.plist"

swiftc -O -parse-as-library \
  -target arm64-apple-macos13.0 \
  -swift-version 5 \
  -framework AppKit \
  -framework SwiftUI \
  -framework CoreImage \
  -framework CryptoKit \
  "$ROOT_DIR/Sources/UdpDiscoveryResponder.swift" \
  "$ROOT_DIR/Sources/ObsWebSocketClient.swift" \
  "$ROOT_DIR/Sources/ObsCamMacApp.swift" \
  -o "$MACOS_DIR/OBS4KCam"

codesign --force --deep --sign - "$APP_DIR" 2>/dev/null || true
echo "Built: $APP_DIR"
