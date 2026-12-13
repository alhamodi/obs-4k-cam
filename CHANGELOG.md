# Changelog — OBS 4K Cam

All notable changes to this project will be documented in this file.

## [2.0.0] — 2026-12-13

### Added
- **Architecture & Security:**
  - Modularized Android `:obscam` into `model/`, `security/`, `data/`, `camera/`, `network/`, `audio/`, and `system/` packages.
  - Added `SecureCredentialStore` (Android Keystore AES-256-GCM) for SRT passphrases.
  - Added `KeychainHelper` (iOS) and `KeychainStore` (macOS) for secure credential storage.
  - Disabled unencrypted Android Auto-Backup (`android:allowBackup="false"`).
- **Camera & Hardware Capabilities:**
  - Real hardware capability inspection (`CapabilityInspector` on Android using `Camera2Base` + `MediaCodecList`; `AVCaptureDevice.formats` probing on iOS).
  - Portrait + Landscape orientation support on Android and iOS (with orientation lock during active stream on Android).
  - Pro Camera Controls: Exposure EV slider + AE Lock, White Balance presets + AWB Lock, Focus Lock + Tap-to-Focus, Zoom slider, Video Stabilization (EIS) toggle, and BT.709 color output (`forceBt709Color(true)`).
  - Real battery & thermal monitoring (`DeviceHealthMonitor` on Android, `ProcessInfo.thermalState` & `UIDevice.batteryLevel` on iOS).
- **Streaming, Telemetry & Diagnostics:**
  - Live SRT telemetry dashboard: colored Connection Quality badge (`EXCELLENT`/`GOOD`/`FAIR`/`POOR`), duration timer, RTT ms, packet loss, dropped frames, reconnect counter, and live mute toggle.
  - Added `SrtConnectionMode` (`Caller` and `Listener`) on iOS.
  - Added `ConnectionTester` (LAN/Hotspot check, UDP 9001 ping, OBS WebSocket 4455 TCP RTT, UDP send test) and real `AudioLevelTester` (`AudioRecord` / `AVAudioRecorder` RMS dBFS meter).
- **Productivity & UI/UX:**
  - Saved Profiles + built-in OBS Studio presets + JSON Export/Import (secrets excluded) + Session History.
  - Full Arabic (RTL) & English (LTR) support and Dark / Light / System themes across Android, iOS, and macOS.
  - Built-in OBS Studio setup guide and Exit Confirmation while live.
- **macOS Companion v2.0.0:**
  - Added Diagnostics tab (real OBS version/scene/stream/record check, UDP port check, macOS Firewall check), OBS presets, Keychain password management, executable Swift unit tests (`MacCompanionTests.swift`), `codesign --verify`, and `.dmg` packaging.
- **macOS Control Center v2.0.0 (Final Stage):**
  - Upgraded macOS Companion (`macos/`) into a multi-camera Broadcast Control Center with real-time Connected Devices tracking via UDP `9001` (`OBS4K_HEARTBEAT`), bidirectional OBS Studio Tally (`PROGRAM` / `PREVIEW` / `NONE`) sent back to Android and iOS apps (`OBS4K_TALLY`), live OBS source preview thumbnails (`GetSourceScreenshot`), OBS Stream/Record controls, multi-cam SRT port allocation (`9000`, `9002`, ...), and a timestamped live Studio Event Log.
  - Wired real UDP heartbeat & Tally reception into Android (`ObsDiscovery.kt`, `MainActivity.kt`, `HeartbeatProtocolTest.kt`) and iOS (`ObsDiscovery.swift`, `StreamManager.swift`, `ContentView.swift`).
  - Added visual Mermaid architecture & sequence diagrams in `OBS_SETUP_GUIDE.md`, executable hardware runner `scripts/android_device_lab.sh`, and final `DEVICE_COMPATIBILITY_REPORT.md` & `PRODUCTION_READINESS.md`.
- **CI/CD & Documentation:**
  - Upgraded `.github/workflows/build-all.yml` to run Android unit tests + lint, build APK + AAB, document iOS signing status clearly, build & test macOS `.app` + `.dmg`, and publish GitHub Releases on `v*` tags.
  - Added full documentation suite (8 markdown docs).

### Fixed
- **Pre-release Audit Fixes (8 bugs caught & resolved):**
  - Android: Added required `?streamid=obscam` query parameter in `MainActivity.kt` / `StreamConfigValidator.buildAndroidSrtUrl` for `RootEncoder 2.8.2` `SrtClient` compatibility.
  - Android: Updated `SrtClient.setPassphrase` and `MainActivity.kt` so clearing an SRT passphrase cleanly resets encryption to `EncryptionType.NONE`.
  - Android: Updated `CapabilityInspector` to read `CameraManager.getCameraCharacteristics` directly before preview opens, and added dynamic FPS chip gating per resolution + WB chip sync.
  - iOS: Fixed `StreamConfigValidator.buildSrtUrl` latency unit from microseconds to milliseconds (`SRTO_LATENCY` in `HaishinKit 2.3.3`).
  - iOS: Fixed `@Sendable` actor isolation capture in `StreamManager.configureCaptureSession`, added real auto-reconnect on unexpected drop (`attemptAutoReconnect`), and dynamic FPS capability labeling.
  - macOS: Added `deinit` and `NSApplication.willTerminateNotification` cleanup in `ObsCamMacApp.swift` and expanded `MacCompanionTests` to 16 tests.
- Prevented selecting unsupported 4K/60fps combinations blindly without verifying sensor & encoder support.
- Fixed macOS `OBS 4K Cam.app` Swift concurrency closure issue and added strict `codesign` verification.

## [1.0.0] — 2026-12-12
- Initial multi-platform release (Android `:obscam`, iOS `HaishinKit` app, macOS companion app, basic GitHub Actions CI).
