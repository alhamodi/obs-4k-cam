#!/usr/bin/env bash
set -euo pipefail

# Real Android Device Lab Verification Runner (via adb)
# Exits with code 2 (BLOCKED) if no physical Android device is attached.
# Optional argument $1: path to built APK (e.g. obscam/build/outputs/apk/debug/obscam-debug.apk)

APK_PATH="${1:-}"

if ! command -v adb >/dev/null 2>&1; then
  echo "STATUS: FAIL — adb is not installed in PATH"
  exit 1
fi

SERIAL="$(adb devices | awk 'NR>1 && $2=="device" {print $1; exit}')"
if [[ -z "$SERIAL" ]]; then
  echo "STATUS: BLOCKED — No physical Android device connected via USB/adb."
  echo "Connect Pixel 8 Pro (or another Android device) with USB Debugging enabled, then re-run:"
  echo "  $0 [path/to/app.apk]"
  exit 2
fi

echo "==> Connected Android Device: $SERIAL"
MODEL="$(adb -s "$SERIAL" shell getprop ro.product.model | tr -d '\r')"
SDK="$(adb -s "$SERIAL" shell getprop ro.build.version.sdk | tr -d '\r')"
REL="$(adb -s "$SERIAL" shell getprop ro.build.version.release | tr -d '\r')"
ABI="$(adb -s "$SERIAL" shell getprop ro.product.cpu.abi | tr -d '\r')"
echo "Device: $MODEL | Android $REL (API $SDK) | ABI: $ABI"

echo ""
echo "==> Camera2 Hardware Inspection (dumpsys media.camera)"
adb -s "$SERIAL" shell dumpsys media.camera | grep -E "Camera ID|Facing|3840x2160|1920x1080|fps|AE|AWB|AF|ZOOM" | head -n 40 || true

echo ""
echo "==> Baseline Battery & Thermal Status"
adb -s "$SERIAL" shell dumpsys battery | grep -E "level|temperature|status|powered" || true
adb -s "$SERIAL" shell dumpsys thermalservice | grep -E "Current thermal status|Temperature" | head -n 15 || true

if [[ -n "$APK_PATH" ]]; then
  if [[ ! -f "$APK_PATH" ]]; then
    echo "ERROR: APK file not found at $APK_PATH"
    exit 1
  fi
  echo ""
  echo "==> Installing APK ($APK_PATH)..."
  adb -s "$SERIAL" install -r "$APK_PATH"
fi

echo ""
echo "==> Checking package installation & permissions (com.obscam.srt4k)"
if adb -s "$SERIAL" shell pm list packages | grep -q "package:com.obscam.srt4k"; then
  adb -s "$SERIAL" shell am start -n com.obscam.srt4k/.MainActivity
  echo "Launched com.obscam.srt4k/.MainActivity. Monitoring logcat for 10 seconds..."
  adb -s "$SERIAL" logcat -c
  sleep 10
  adb -s "$SERIAL" logcat -d -t 50 | grep -iE "obscam|srt|camera2|encoder" || true
else
  echo "Package com.obscam.srt4k is not installed yet on $SERIAL. Pass APK path as argument 1."
  exit 2
fi

echo ""
echo "==> Post-Check Battery & Thermal Status"
adb -s "$SERIAL" shell dumpsys battery | grep -E "level|temperature" || true
echo "STATUS: COMPLETED ON DEVICE $SERIAL ($MODEL)"
