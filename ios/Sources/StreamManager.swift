import AVFoundation
import CoreMedia
import Foundation
import HaishinKit
import SRTHaishinKit
import SwiftUI
import UIKit
import VideoToolbox

@MainActor
final class StreamManager: ObservableObject {
    private let profilesKey = "obs_4k_cam_ios_profiles_v2"
    private let activeIdKey = "obs_4k_cam_ios_active_profile_v2"
    private let historyKey = "obs_4k_cam_ios_history_v2"

    @AppStorage("theme_pref") var themePrefRaw: String = AppThemePreference.dark.rawValue
    @AppStorage("lang_pref") var langPrefRaw: String = AppLanguagePreference.arabic.rawValue

    @Published var profiles: [StreamProfile] = []
    @Published var activeProfile: StreamProfile = StreamProfile.builtInPresets()[0]
    @Published var passphraseInput: String = ""
    @Published var history: [StreamSessionRecord] = []
    @Published var capabilities = CameraCapabilities()

    @Published var isStreaming = false
    @Published var isConnecting = false
    @Published var isTorchOn = false
    @Published var isFrontCamera = false
    @Published var isAudioMuted = false
    @Published var isTestingMic = false
    @Published var micLevelPercent: Int = 0
    @Published var micLevelDb: Int = -60

    // Pro Camera States
    @Published var zoomFactor: CGFloat = 1.0
    @Published var exposureBias: Float = 0.0
    @Published var isExposureLocked = false
    @Published var isWhiteBalanceLocked = false
    @Published var isFocusLocked = false

    // Telemetry
    @Published var statusMessage = "جاهز للبث"
    @Published var statsLine = "3840x2160 • 30fps • HEVC"
    @Published var telemetryLine = "Loss: 0 • Drop: 0"
    @Published var durationText = "00:00:00"
    @Published var quality: ConnectionQuality = .offline
    @Published var batteryPercent: Int = 100
    @Published var thermalWarningText: String? = nil
    @Published var permissionAlertText: String? = nil
    @Published var diagnosticText: String = ""
    @Published var isError = false
    @Published var capabilityWarning: String? = nil
    @Published var tallyState: String = "NONE"
    @Published var cameraOperatorName: String = UIDevice.current.name
    @Published var lastRemoteCommandNotice: String? = nil

    private var lastRemoteCommandId: Int = 0

    let mixer = MediaMixer()
    let previewView = MTHKView(frame: .zero)

    private var connection: SRTConnection?
    private var stream: SRTStream?
    private var statsTask: Task<Void, Never>?
    private var heartbeatTask: Task<Void, Never>?
    private var micTestTask: Task<Void, Never>?
    private var lastMeasuredMbps: Double = 0.0
    private var audioRecorder: AVAudioRecorder?
    private var lastBytesSent: UInt64 = 0
    private var lastLostPackets: Int32 = 0
    private var lastDroppedPackets: Int32 = 0
    private var reconnectCount = 0
    private var streamStartDate: Date?
    private var bitrateSamples: [Double] = []
    private var currentVideoDevice: AVCaptureDevice?
    private var userStopped = false

    var isArabic: Bool { langPrefRaw == AppLanguagePreference.arabic.rawValue }

    var themePreference: AppThemePreference {
        get { AppThemePreference(rawValue: themePrefRaw) ?? .dark }
        set { themePrefRaw = newValue.rawValue }
    }

    var languagePreference: AppLanguagePreference {
        get { AppLanguagePreference(rawValue: langPrefRaw) ?? .arabic }
        set { langPrefRaw = newValue.rawValue }
    }

    init() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        loadStorage()
        updateBatteryAndThermal()
        startHeartbeatLoop()
    }

    deinit {
        heartbeatTask?.cancel()
        statsTask?.cancel()
        micTestTask?.cancel()
    }

    private func startHeartbeatLoop() {
        heartbeatTask?.cancel()
        heartbeatTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if Task.isCancelled { break }
                let host = self.activeProfile.hostIp.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !host.isEmpty else {
                    self.tallyState = "NONE"
                    continue
                }
                let devId = UIDevice.current.identifierForVendor?.uuidString.prefix(8).description ?? "ios-cam"
                let devName = self.cameraOperatorName.isEmpty ? UIDevice.current.name : self.cameraOperatorName
                let res = self.resolveSupportedResolution()
                let fps = self.resolveSupportedFps(for: res)
                let state = self.isStreaming ? "LIVE" : (self.isConnecting ? "CONNECTING" : "IDLE")
                let qualityLabel: String = switch self.quality {
                case .excellent: "EXCELLENT"
                case .good: "GOOD"
                case .fair: "FAIR"
                case .poor: "POOR"
                case .offline: "OFFLINE"
                }
                let muted = self.isAudioMuted || !self.activeProfile.audioEnabled
                let reply = await ObsDiscovery.sendCompanionHeartbeat(
                    hostIp: host,
                    deviceId: devId,
                    deviceName: devName,
                    state: state,
                    srtPort: self.activeProfile.port,
                    resolution: "\(Int(res.size.width))x\(Int(res.size.height))",
                    fps: fps,
                    mbps: self.isStreaming ? self.lastMeasuredMbps : 0.0,
                    quality: qualityLabel,
                    rttMs: 0,
                    batteryPct: self.batteryPercent,
                    tempC: 0.0,
                    audioDb: muted ? -60 : -18,
                    audioMuted: muted,
                    codec: self.activeProfile.codec.rawValue
                )
                self.tallyState = reply?.tally ?? "NONE"
                if let cmdId = reply?.commandId,
                   cmdId > self.lastRemoteCommandId,
                   let cmdPayload = reply?.commandPayload {
                    self.lastRemoteCommandId = cmdId
                    await self.handleRemoteOperatorCommand(cmdPayload)
                }
            }
        }
    }

    private func handleRemoteOperatorCommand(_ payload: String) async {
        let parts = payload.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        let op = parts.first ?? ""
        switch op {
        case "RENAME":
            let newName = payload.dropFirst("RENAME:".count).trimmingCharacters(in: .whitespacesAndNewlines)
            if !newName.isEmpty {
                cameraOperatorName = newName
                activeProfile.name = newName
                saveActiveProfileChanges()
                lastRemoteCommandNotice = "Renamed → \(newName)"
            }
        case "SET_PORT":
            if parts.count > 1, let newPort = Int(parts[1]), (1024...65535).contains(newPort) {
                activeProfile.port = newPort
                saveActiveProfileChanges()
                lastRemoteCommandNotice = "Port → \(newPort)"
            }
        case "SET_MUTE":
            let mute = parts.count > 1 && parts[1] == "1"
            isAudioMuted = mute
            await applyMuteState()
            lastRemoteCommandNotice = mute ? "Remote Mute ON" : "Remote Mute OFF"
        case "SET_VIDEO":
            if parts.count >= 5 {
                let res = StreamResolution(rawValue: parts[1]) ?? activeProfile.resolution
                let fps = Int(parts[2]) ?? activeProfile.fps
                let mbps = Int(parts[3]) ?? activeProfile.bitrateMbps
                let codec = StreamCodecOption(rawValue: parts[4]) ?? activeProfile.codec
                activeProfile.resolution = res
                activeProfile.fps = fps
                activeProfile.bitrateMbps = min(50, max(2, mbps))
                activeProfile.codec = codec
                saveActiveProfileChanges()
                lastRemoteCommandNotice = "Video → \(res.rawValue)@\(fps)"
                if !isStreaming {
                    await configureCaptureSession()
                }
            }
        case "START_STREAM":
            if !isStreaming && !isConnecting {
                lastRemoteCommandNotice = "Remote Start"
                await startStreaming()
            }
        case "STOP_STREAM":
            if isStreaming || isConnecting {
                lastRemoteCommandNotice = "Remote Stop"
                await stopStreaming(endReason: "Remote Director Stop")
            }
        case "RECONNECT":
            lastRemoteCommandNotice = "Remote Reconnect"
            if isStreaming || isConnecting {
                await stopStreaming(endReason: "Remote Reconnect")
            }
            await startStreaming()
        default:
            break
        }
    }

    // MARK: - Storage & Profiles

    private func loadStorage() {
        if let data = UserDefaults.standard.data(forKey: profilesKey),
           let decoded = try? JSONDecoder().decode([StreamProfile].self, from: data),
           !decoded.isEmpty {
            profiles = decoded
        } else {
            profiles = StreamProfile.builtInPresets()
            saveProfiles()
        }

        let savedId = UserDefaults.standard.string(forKey: activeIdKey)
        activeProfile = profiles.first(where: { $0.id == savedId }) ?? profiles[0]
        passphraseInput = KeychainHelper.loadPassphrase(forProfileId: activeProfile.id)

        if let hData = UserDefaults.standard.data(forKey: historyKey),
           let hDecoded = try? JSONDecoder().decode([StreamSessionRecord].self, from: hData) {
            history = hDecoded
        }
    }

    func saveActiveProfileChanges() {
        if let idx = profiles.firstIndex(where: { $0.id == activeProfile.id }) {
            profiles[idx] = activeProfile
        } else {
            profiles.insert(activeProfile, at: 0)
        }
        saveProfiles()
        UserDefaults.standard.set(activeProfile.id, forKey: activeIdKey)
        KeychainHelper.savePassphrase(passphraseInput, forProfileId: activeProfile.id)
    }

    func selectProfile(_ profile: StreamProfile) {
        activeProfile = profile
        UserDefaults.standard.set(profile.id, forKey: activeIdKey)
        passphraseInput = KeychainHelper.loadPassphrase(forProfileId: profile.id)
        if !isStreaming {
            Task { await configureCaptureSession() }
        }
    }

    func createNewProfile() {
        let created = StreamProfile(
            name: "Studio \(profiles.count + 1)",
            hostIp: activeProfile.hostIp,
            port: activeProfile.port
        )
        profiles.insert(created, at: 0)
        saveProfiles()
        selectProfile(created)
    }

    func deleteActiveProfile() {
        guard profiles.count > 1 else { return }
        let removedId = activeProfile.id
        profiles.removeAll { $0.id == removedId }
        KeychainHelper.deletePassphrase(forProfileId: removedId)
        saveProfiles()
        selectProfile(profiles[0])
    }

    func exportProfilesJson() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(profiles),
              let text = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return text
    }

    func importProfilesJson(_ json: String) -> Int {
        guard let data = json.data(using: .utf8),
              let imported = try? JSONDecoder().decode([StreamProfile].self, from: data),
              !imported.isEmpty else {
            return 0
        }
        for item in imported {
            if let idx = profiles.firstIndex(where: { $0.id == item.id }) {
                profiles[idx] = item
            } else {
                profiles.append(item)
            }
        }
        saveProfiles()
        return imported.count
    }

    func clearHistory() {
        history.removeAll()
        UserDefaults.standard.removeObject(forKey: historyKey)
    }

    private func saveProfiles() {
        if let data = try? JSONEncoder().encode(profiles) {
            UserDefaults.standard.set(data, forKey: profilesKey)
        }
    }

    private func appendHistory(_ record: StreamSessionRecord) {
        history.insert(record, at: 0)
        if history.count > 30 { history = Array(history.prefix(30)) }
        if let data = try? JSONEncoder().encode(history) {
            UserDefaults.standard.set(data, forKey: historyKey)
        }
    }

    // MARK: - Camera & Capabilities

    func setupCamera() async {
        let camGranted = await AVCaptureDevice.requestAccess(for: .video)
        guard camGranted else {
            isError = true
            permissionAlertText = isArabic
                ? "تم رفض صلاحية الكاميرا. فعّلها من الإعدادات."
                : "Camera permission denied. Enable it in Settings."
            statusMessage = permissionAlertText ?? ""
            return
        }
        permissionAlertText = nil

        if activeProfile.audioEnabled {
            let micOk = await AVCaptureDevice.requestAccess(for: .audio)
            if !micOk {
                permissionAlertText = isArabic
                    ? "تم رفض صلاحية الميكروفون."
                    : "Microphone permission denied."
            }
        }

        await mixer.addOutput(previewView)
        await configureCaptureSession()
        await mixer.startCapturing()

        if activeProfile.hostIp.isEmpty && activeProfile.srtMode == .caller {
            await discoverObs(autoStart: false)
        }
    }

    func configureCaptureSession() async {
        let position: AVCaptureDevice.Position = isFrontCamera ? .front : .back
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position)
            ?? AVCaptureDevice.default(for: .video) else {
            capabilities = CameraCapabilities(hasCamera: false)
            isError = true
            statusMessage = isArabic ? "لا توجد كاميرا متاحة" : "No camera device available"
            return
        }
        currentVideoDevice = device
        inspectCapabilities(for: device)

        let chosenRes = resolveSupportedResolution()
        let chosenFps = resolveSupportedFps(for: chosenRes)
        if chosenRes != activeProfile.resolution || chosenFps != activeProfile.fps {
            capabilityWarning = isArabic
                ? "تنبيه: \(activeProfile.resolution.rawValue) @ \(activeProfile.fps)fps غير مدعوم لهذه الكاميرا، تم ضبط \(chosenRes.rawValue) @ \(chosenFps)fps"
                : "Notice: \(activeProfile.resolution.rawValue) @ \(activeProfile.fps)fps unsupported on active sensor; using \(chosenRes.rawValue) @ \(chosenFps)fps"
        } else {
            capabilityWarning = nil
        }

        await mixer.setSessionPreset(chosenRes.preset)
        await mixer.setVideoOrientation(currentVideoOrientation())
        try? await mixer.setFrameRate(Float64(chosenFps))

        do {
            try await mixer.attachVideo(device, track: 0)
        } catch {
            isError = true
            statusMessage = isArabic
                ? "تعذر تشغيل الكاميرا: \(error.localizedDescription)"
                : "Camera failed: \(error.localizedDescription)"
            return
        }

        let stabilizationEnabled = activeProfile.stabilizationEnabled
        await mixer.configuration { session in
            for conn in session.connections where conn.isVideoStabilizationSupported {
                conn.preferredVideoStabilizationMode = stabilizationEnabled ? .auto : .off
            }
        }

        if activeProfile.audioEnabled, let mic = AVCaptureDevice.default(for: .audio) {
            try? await mixer.attachAudio(mic, track: 0)
        } else {
            try? await mixer.attachAudio(nil, track: 0)
        }
        await applyMuteState()

        let size = chosenRes.size
        statsLine = "\(Int(size.width))x\(Int(size.height)) • \(chosenFps)fps • \(activeProfile.codec.rawValue)"
    }

    private func inspectCapabilities(for device: AVCaptureDevice) {
        var resSet: Set<StreamResolution> = []
        var fpsMap: [StreamResolution: Set<Int>] = [:]
        for res in StreamResolution.allCases {
            var supportedRates: Set<Int> = []
            for format in device.formats {
                let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
                guard Int(dims.width) >= Int(res.size.width),
                      Int(dims.height) >= Int(res.size.height) else { continue }
                for range in format.videoSupportedFrameRateRanges {
                    for candidate in [24, 30, 60] where Double(candidate) <= range.maxFrameRate + 0.1 {
                        supportedRates.insert(candidate)
                    }
                }
            }
            if !supportedRates.isEmpty {
                resSet.insert(res)
                fpsMap[res] = supportedRates
            }
        }
        if resSet.isEmpty {
            resSet = [.hd1080, .hd720]
            fpsMap[.hd1080] = [24, 30]
            fpsMap[.hd720] = [24, 30]
        }

        capabilities = CameraCapabilities(
            hasCamera: true,
            supportedResolutions: resSet,
            supportedFpsByResolution: fpsMap,
            minZoom: 1.0,
            maxZoom: min(device.activeFormat.videoMaxZoomFactor, 8.0),
            minExposureBias: device.minExposureTargetBias,
            maxExposureBias: device.maxExposureTargetBias,
            supportsTorch: device.hasTorch
        )
        zoomFactor = min(max(device.videoZoomFactor, 1.0), capabilities.maxZoom)
        exposureBias = device.exposureTargetBias
    }

    private func resolveSupportedResolution() -> StreamResolution {
        if capabilities.supportedResolutions.contains(activeProfile.resolution) {
            return activeProfile.resolution
        }
        if capabilities.supportedResolutions.contains(.hd1080) { return .hd1080 }
        return .hd720
    }

    private func resolveSupportedFps(for res: StreamResolution) -> Int {
        let rates = capabilities.supportedFps(for: res)
        if rates.contains(activeProfile.fps) { return activeProfile.fps }
        if rates.contains(30) { return 30 }
        return rates.max() ?? 30
    }

    // MARK: - Pro Camera Controls

    func applyZoom(_ factor: CGFloat) {
        guard let device = currentVideoDevice else { return }
        let clamped = min(max(factor, 1.0), capabilities.maxZoom)
        do {
            try device.lockForConfiguration()
            device.videoZoomFactor = clamped
            device.unlockForConfiguration()
            zoomFactor = clamped
        } catch {}
    }

    func applyExposure(bias: Float, locked: Bool) {
        guard let device = currentVideoDevice else { return }
        let clamped = min(max(bias, device.minExposureTargetBias), device.maxExposureTargetBias)
        do {
            try device.lockForConfiguration()
            device.setExposureTargetBias(clamped)
            if locked && device.isExposureModeSupported(.locked) {
                device.exposureMode = .locked
            } else if device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposureMode = .continuousAutoExposure
            }
            device.unlockForConfiguration()
            exposureBias = clamped
            isExposureLocked = locked
        } catch {}
    }

    func setWhiteBalanceLocked(_ locked: Bool) {
        guard let device = currentVideoDevice else { return }
        do {
            try device.lockForConfiguration()
            if locked && device.isWhiteBalanceModeSupported(.locked) {
                device.whiteBalanceMode = .locked
            } else if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                device.whiteBalanceMode = .continuousAutoWhiteBalance
            }
            device.unlockForConfiguration()
            isWhiteBalanceLocked = locked
        } catch {}
    }

    func setFocusLocked(_ locked: Bool) {
        guard let device = currentVideoDevice else { return }
        do {
            try device.lockForConfiguration()
            if locked && device.isFocusModeSupported(.locked) {
                device.focusMode = .locked
            } else if device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusMode = .continuousAutoFocus
            }
            device.unlockForConfiguration()
            isFocusLocked = locked
        } catch {}
    }

    func tapToFocus(normalizedPoint: CGPoint) {
        guard let device = currentVideoDevice else { return }
        do {
            try device.lockForConfiguration()
            if device.isFocusPointOfInterestSupported && device.isFocusModeSupported(.autoFocus) {
                device.focusPointOfInterest = normalizedPoint
                device.focusMode = .autoFocus
            }
            if device.isExposurePointOfInterestSupported && device.isExposureModeSupported(.autoExpose) {
                device.exposurePointOfInterest = normalizedPoint
                device.exposureMode = .autoExpose
            }
            device.unlockForConfiguration()
        } catch {}
    }

    func toggleMute() async {
        isAudioMuted.toggle()
        await applyMuteState()
    }

    private func applyMuteState() async {
        var settings = await mixer.audioMixerSettings
        settings.isMuted = isAudioMuted || !activeProfile.audioEnabled
        await mixer.setAudioMixerSettings(settings)
    }

    // MARK: - QR Pairing & Discovery

    @discardableResult
    func applyPairingUrl(_ raw: String) -> Bool {
        guard let parsed = QrPairingParser.parse(raw) else { return false }
        isError = false
        if let host = parsed.host, !host.isEmpty {
            activeProfile.hostIp = host
        }
        if let port = parsed.port {
            activeProfile.port = port
        }
        if let name = parsed.cameraName, !name.isEmpty {
            cameraOperatorName = name
        }
        saveActiveProfileChanges()
        if !activeProfile.hostIp.isEmpty {
            statusMessage = isArabic
                ? "تم الربط عبر QR: \(cameraOperatorName) (\(activeProfile.hostIp):\(activeProfile.port))"
                : "QR Paired: \(cameraOperatorName) (\(activeProfile.hostIp):\(activeProfile.port))"
            if !isStreaming {
                startStreaming()
            }
        } else if let tok = parsed.token, let sig = parsed.signalBaseUrl {
            statusMessage = isArabic ? "جاري جلب إعدادات QR من السحابة…" : "Resolving Cloud QR session…"
            Task {
                await resolveCloudQrAndStart(token: tok, signalBaseUrl: sig)
            }
        } else {
            statusMessage = isArabic
                ? "تم مسح رمز QR — جاري البحث عن الماك…"
                : "QR scanned — discovering Mac…"
            Task { await discoverObs(autoStart: true) }
        }
        return true
    }

    private func resolveCloudQrAndStart(token: String, signalBaseUrl: String) async {
        let trimmed = signalBaseUrl.hasSuffix("/") ? String(signalBaseUrl.dropLast()) : signalBaseUrl
        if let url = URL(string: "\(trimmed)/api/pair-info/\(token)"),
           let (data, resp) = try? await URLSession.shared.data(from: url),
           let http = resp as? HTTPURLResponse, http.statusCode == 200,
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let sHost = obj["srtHost"] as? String ?? ""
            let sPort = obj["srtPort"] as? Int ?? activeProfile.port
            let sName = obj["cameraName"] as? String ?? cameraOperatorName
            if !sHost.isEmpty {
                activeProfile.hostIp = sHost
                activeProfile.port = sPort
                cameraOperatorName = sName
                saveActiveProfileChanges()
                statusMessage = isArabic
                    ? "تم الربط عبر QR: \(sName) (\(sHost):\(sPort))"
                    : "QR Paired: \(sName) (\(sHost):\(sPort))"
                if !isStreaming {
                    startStreaming()
                }
                return
            }
        }
        await discoverObs(autoStart: true)
    }

    func discoverObs(autoStart: Bool) async {
        isError = false
        statusMessage = isArabic ? "جاري البحث عن OBS…" : "Discovering OBS…"
        let result = await ObsDiscovery.findObsHost()
        if let found = result.ip, !found.isEmpty {
            activeProfile.hostIp = found
            if let discoveredPort = result.port {
                activeProfile.port = discoveredPort
            }
            saveActiveProfileChanges()
            let name = result.hostName ?? found
            statusMessage = isArabic ? "تم العثور على \(name) (\(found))" : "Found \(name) (\(found))"
            if autoStart && !isStreaming {
                await startStreaming()
            }
        } else {
            isError = true
            let local = result.localIps.first ?? "-"
            statusMessage = isArabic ? "لم يُعثر على OBS (IP الهاتف: \(local))" : "OBS not found (Phone IP: \(local))"
        }
    }

    func runDiagnostics() async {
        diagnosticText = isArabic ? "جاري فحص الشبكة والمنفذ…" : "Running connection diagnostics…"
        let report = await ObsDiscovery.runDiagnostics(hostIp: activeProfile.hostIp, port: activeProfile.port)
        diagnosticText =
            "LAN/Hotspot: \(report.hasLocalNetwork ? "OK (\(report.localIp ?? "-"))" : "MISSING") | " +
            "Companion UDP: \(report.companionUdpResponsive ? "OK" : "No") | " +
            "OBS WS: \(report.obsWsReachable ? "OK (\(report.rttMs ?? 0)ms)" : "Closed") | " +
            "UDP Send: \(report.udpSendOk ? "OK" : "Failed")"
    }

    func toggleMicTest() {
        if isTestingMic {
            stopMicTest()
            return
        }
        guard !isStreaming else { return }
        Task {
            let ok = await AVCaptureDevice.requestAccess(for: .audio)
            guard ok else {
                permissionAlertText = isArabic ? "تم رفض صلاحية الميكروفون" : "Microphone permission denied"
                return
            }
            startMicTestInternal()
        }
    }

    private func startMicTestInternal() {
        stopMicTest()
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatAppleLossless),
            AVSampleRateKey: 48000.0,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.min.rawValue
        ]
        let url = URL(fileURLWithPath: "/dev/null")
        do {
            try AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
            let recorder = try AVAudioRecorder(url: url, settings: settings)
            recorder.isMeteringEnabled = true
            recorder.record()
            audioRecorder = recorder
            isTestingMic = true
            micTestTask = Task { [weak self] in
                while let self, !Task.isCancelled, let rec = self.audioRecorder {
                    rec.updateMeters()
                    let db = Int(rec.averagePower(forChannel: 0))
                    let norm = max(0, min(100, (db + 60) * 100 / 60))
                    self.micLevelDb = max(-60, min(0, db))
                    self.micLevelPercent = norm
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
            }
        } catch {
            diagnosticText = "Mic test failed: \(error.localizedDescription)"
        }
    }

    func stopMicTest() {
        micTestTask?.cancel()
        micTestTask = nil
        audioRecorder?.stop()
        audioRecorder = nil
        isTestingMic = false
    }

    // MARK: - Streaming

    func toggleStreaming() async {
        if isStreaming || isConnecting {
            await stopStreaming(endReason: "Stopped by user")
        } else {
            await startStreaming()
        }
    }

    func startStreaming() async {
        stopMicTest()
        guard capabilities.hasCamera else {
            isError = true
            statusMessage = isArabic ? "لا توجد كاميرا متاحة" : "No camera hardware"
            return
        }

        if activeProfile.srtMode == .caller &&
            activeProfile.hostIp.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            await discoverObs(autoStart: true)
            return
        }

        if let validationError = StreamConfigValidator.validate(profile: activeProfile, passphrase: passphraseInput) {
            isError = true
            statusMessage = isArabic
                ? "إعداد غير صالح (\(validationError))"
                : "Invalid config (\(validationError))"
            return
        }

        userStopped = false
        reconnectCount = 0
        bitrateSamples = []
        lastLostPackets = 0
        lastDroppedPackets = 0
        isError = false
        isConnecting = true
        statusMessage = activeProfile.srtMode == .listener
            ? (isArabic ? "بانتظار سحب OBS على منفذ \(activeProfile.port)…" : "Listening for OBS on port \(activeProfile.port)…")
            : (isArabic ? "جاري الاتصال بـ \(activeProfile.hostIp)…" : "Connecting to \(activeProfile.hostIp)…")

        await configureCaptureSession()
        let chosenRes = resolveSupportedResolution()
        let chosenFps = resolveSupportedFps(for: chosenRes)

        let conn = SRTConnection()
        let srtStream = SRTStream(connection: conn)
        self.connection = conn
        self.stream = srtStream

        let profileLevel = activeProfile.codec == .hevc
            ? (kVTProfileLevel_HEVC_Main_AutoLevel as String)
            : (kVTProfileLevel_H264_High_AutoLevel as String)

        let videoSettings = VideoCodecSettings(
            videoSize: chosenRes.size,
            bitRate: activeProfile.bitrateMbps * 1_000_000,
            profileLevel: profileLevel,
            scalingMode: .trim,
            bitRateMode: .average,
            maxKeyFrameIntervalDuration: 1,
            allowFrameReordering: false,
            isLowLatencyRateControlEnabled: true,
            isHardwareAcceleratedEnabled: true,
            expectedFrameRate: Double(chosenFps),
            codec: activeProfile.codec == .hevc ? .hevc : .h264
        )

        do {
            await srtStream.setExpectedMedias(activeProfile.audioEnabled ? [.video, .audio] : [.video])
            try await srtStream.setVideoSettings(videoSettings)
            if activeProfile.audioEnabled {
                try await srtStream.setAudioSettings(AudioCodecSettings(bitRate: 128_000))
            }

            guard let srtUrl = StreamConfigValidator.buildSrtUrl(profile: activeProfile, passphrase: passphraseInput) else {
                throw NSError(domain: "Obs4KCam", code: -1, userInfo: [NSLocalizedDescriptionKey: "Malformed SRT URL"])
            }
            try await conn.connect(srtUrl)
            await mixer.addOutput(srtStream)
            await srtStream.publish()

            streamStartDate = Date()
            isConnecting = false
            isStreaming = true
            quality = .excellent
            statusMessage = "LIVE • \(Int(chosenRes.size.width))x\(Int(chosenRes.size.height)) \(activeProfile.codec.rawValue)"
            startStatsLoop(resolution: chosenRes, fps: chosenFps)
        } catch {
            await stopStreaming(endReason: "Connect error: \(error.localizedDescription)")
            isError = true
            statusMessage = isArabic
                ? "فشل الاتصال: \(error.localizedDescription)"
                : "Connection failed: \(error.localizedDescription)"
        }
    }

    func stopStreaming(endReason: String = "Stopped") async {
        let wasLive = isStreaming || streamStartDate != nil
        userStopped = true
        statsTask?.cancel()
        statsTask = nil
        lastBytesSent = 0

        if let srtStream = stream {
            await mixer.removeOutput(srtStream)
            await srtStream.close()
        }
        if let conn = connection {
            await conn.close()
        }
        stream = nil
        connection = nil
        isConnecting = false
        isStreaming = false
        quality = .offline
        lastMeasuredMbps = 0.0
        durationText = "00:00:00"

        if wasLive, let start = streamStartDate {
            let duration = max(0, Int(Date().timeIntervalSince(start)))
            let avgMbps = bitrateSamples.isEmpty ? 0.0 : (bitrateSamples.reduce(0, +) / Double(bitrateSamples.count))
            let res = resolveSupportedResolution()
            let fps = resolveSupportedFps(for: res)
            appendHistory(
                StreamSessionRecord(
                    startedAt: start,
                    durationSeconds: duration,
                    profileName: activeProfile.name,
                    target: activeProfile.srtMode == .listener
                        ? "Listener:\(activeProfile.port)"
                        : "\(activeProfile.hostIp):\(activeProfile.port)",
                    resolutionLabel: res.rawValue,
                    fps: fps,
                    codec: activeProfile.codec.rawValue,
                    avgMbps: avgMbps,
                    reconnectCount: reconnectCount,
                    endReason: endReason
                )
            )
            streamStartDate = nil
        }

        if !isError {
            statusMessage = isArabic ? "جاهز للبث" : "Ready"
        }
    }

    func switchCamera() async {
        isFrontCamera.toggle()
        isTorchOn = false
        await configureCaptureSession()
    }

    func toggleTorch() async {
        guard !isFrontCamera, capabilities.supportsTorch else { return }
        isTorchOn.toggle()
        await mixer.setTorchEnabled(isTorchOn)
    }

    func updateVideoOrientationOnRotate() async {
        guard !isStreaming else { return }
        await mixer.setVideoOrientation(currentVideoOrientation())
    }

    private func startStatsLoop(resolution: StreamResolution, fps: Int) {
        statsTask?.cancel()
        lastBytesSent = 0
        statsTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                self.updateBatteryAndThermal()
                if let start = self.streamStartDate {
                    let secs = max(0, Int(Date().timeIntervalSince(start)))
                    self.durationText = String(format: "%02d:%02d:%02d", secs / 3600, (secs % 3600) / 60, secs % 60)
                }
                guard let conn = self.connection, self.isStreaming else { break }
                let stillConnected = await conn.connected
                if !stillConnected && !self.userStopped {
                    await self.attemptAutoReconnect(resolution: resolution, fps: fps)
                    break
                }
                if let perf = await conn.performanceData {
                    let delta = perf.byteSentTotal >= self.lastBytesSent ? (perf.byteSentTotal - self.lastBytesSent) : 0
                    self.lastBytesSent = perf.byteSentTotal
                    let mbps = Double(delta * 8) / 1_000_000.0
                    self.lastMeasuredMbps = mbps
                    self.bitrateSamples.append(mbps)

                    let lostDelta = max(0, perf.pktSndLossTotal - self.lastLostPackets)
                    let dropDelta = max(0, perf.pktSndDropTotal - self.lastDroppedPackets)
                    self.lastLostPackets = perf.pktSndLossTotal
                    self.lastDroppedPackets = perf.pktSndDropTotal

                    if dropDelta >= 15 || lostDelta >= 20 {
                        self.quality = .poor
                    } else if dropDelta >= 5 || lostDelta >= 5 {
                        self.quality = .fair
                    } else if dropDelta > 0 || lostDelta > 0 {
                        self.quality = .good
                    } else {
                        self.quality = .excellent
                    }

                    self.statsLine = String(
                        format: "%dx%d • %dfps • %.1f Mbps • %@",
                        Int(resolution.size.width),
                        Int(resolution.size.height),
                        fps,
                        mbps,
                        self.activeProfile.codec.rawValue
                    )
                    self.telemetryLine = "Loss:\(perf.pktSndLossTotal) • Drop:\(perf.pktSndDropTotal) • Re:\(self.reconnectCount) • Bat:\(self.batteryPercent)%"
                }
            }
        }
    }

    private func attemptAutoReconnect(resolution: StreamResolution, fps: Int) async {
        guard activeProfile.srtMode == .caller,
              let srtUrl = StreamConfigValidator.buildSrtUrl(profile: activeProfile, passphrase: passphraseInput) else {
            await stopStreaming(endReason: "Connection lost")
            return
        }

        let maxRetries = 15
        for attempt in 1...maxRetries {
            if userStopped || Task.isCancelled { return }
            reconnectCount += 1
            isConnecting = true
            isStreaming = false
            quality = .poor
            statusMessage = isArabic ? "إعادة الاتصال (\(attempt)/\(maxRetries))…" : "Reconnecting (\(attempt)/\(maxRetries))…"

            if let oldStream = stream {
                await mixer.removeOutput(oldStream)
                await oldStream.close()
            }
            if let oldConn = connection {
                await oldConn.close()
            }

            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if userStopped || Task.isCancelled { return }

            let conn = SRTConnection()
            let srtStream = SRTStream(connection: conn)
            connection = conn
            stream = srtStream

            let profileLevel = activeProfile.codec == .hevc
                ? (kVTProfileLevel_HEVC_Main_AutoLevel as String)
                : (kVTProfileLevel_H264_High_AutoLevel as String)
            let videoSettings = VideoCodecSettings(
                videoSize: resolution.size,
                bitRate: activeProfile.bitrateMbps * 1_000_000,
                profileLevel: profileLevel,
                scalingMode: .trim,
                bitRateMode: .average,
                maxKeyFrameIntervalDuration: 1,
                allowFrameReordering: false,
                isLowLatencyRateControlEnabled: true,
                isHardwareAcceleratedEnabled: true,
                expectedFrameRate: Double(fps),
                codec: activeProfile.codec == .hevc ? .hevc : .h264
            )

            do {
                await srtStream.setExpectedMedias(activeProfile.audioEnabled ? [.video, .audio] : [.video])
                try await srtStream.setVideoSettings(videoSettings)
                if activeProfile.audioEnabled {
                    try await srtStream.setAudioSettings(AudioCodecSettings(bitRate: 128_000))
                }
                try await conn.connect(srtUrl)
                await mixer.addOutput(srtStream)
                await srtStream.publish()

                isConnecting = false
                isStreaming = true
                quality = .good
                statusMessage = "LIVE • \(Int(resolution.size.width))x\(Int(resolution.size.height)) \(activeProfile.codec.rawValue)"
                startStatsLoop(resolution: resolution, fps: fps)
                return
            } catch {
                continue
            }
        }

        isError = true
        await stopStreaming(endReason: "Reconnect exhausted")
        statusMessage = isArabic ? "انقطع الاتصال وتعذرت الاستعادة" : "Disconnected after retries"
    }

    private func updateBatteryAndThermal() {
        let lvl = UIDevice.current.batteryLevel
        batteryPercent = lvl >= 0 ? Int(lvl * 100) : 100
        let state = ProcessInfo.processInfo.thermalState
        switch state {
        case .serious, .critical:
            thermalWarningText = isArabic
                ? "تنبيه حرارة مرتفعة — يُنصح بـ 1080p أو التعتيم"
                : "High thermal state — consider 1080p or Dimmer"
        default:
            thermalWarningText = nil
        }
    }

    private func currentVideoOrientation() -> AVCaptureVideoOrientation {
        let orientation = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?.interfaceOrientation
        switch orientation {
        case .portrait: return .portrait
        case .portraitUpsideDown: return .portraitUpsideDown
        case .landscapeLeft: return .landscapeLeft
        default: return .landscapeRight
        }
    }
}
