import CryptoKit
import Darwin
import Foundation

struct MacObsPreset: Identifiable, Hashable {
    let id: String
    let name: String
    let port: Int
    let latencyMs: Int
    let note: String

    static let all: [MacObsPreset] = [
        MacObsPreset(id: "4k30", name: "4K 30fps Ultra Low (50ms)", port: 9000, latencyMs: 50, note: "HEVC 16 Mbps • 5 GHz Hotspot"),
        MacObsPreset(id: "1080p60", name: "1080p 60fps Smooth (50ms)", port: 9000, latencyMs: 50, note: "HEVC 12 Mbps • 5 GHz Hotspot"),
        MacObsPreset(id: "reliable", name: "Reliable Buffer (120ms)", port: 9000, latencyMs: 120, note: "Best for noisy Wi-Fi")
    ]
}

enum SrtUrlBuilder {
    static func isValidPort(_ port: Int) -> Bool {
        (1...65535).contains(port)
    }

    static func isValidLatencyMs(_ latencyMs: Int) -> Bool {
        (20...2000).contains(latencyMs)
    }

    static func listenerUrl(port: Int, latencyMs: Int) -> String {
        let safePort = isValidPort(port) ? port : 9000
        let safeLatency = isValidLatencyMs(latencyMs) ? latencyMs : 50
        return "srt://0.0.0.0:\(safePort)?mode=listener&latency=\(safeLatency * 1000)"
    }

    static func callerUrl(hostIp: String, port: Int) -> String {
        let safeIp = hostIp.trimmingCharacters(in: .whitespacesAndNewlines)
        let safePort = isValidPort(port) ? port : 9000
        return "srt://\(safeIp.isEmpty ? "127.0.0.1" : safeIp):\(safePort)"
    }

    static func relayPort(forSrtPort port: Int) -> Int {
        let safePort = isValidPort(port) ? port : 9000
        return safePort <= 64535 ? (safePort + 1000) : (safePort - 1000)
    }

    static func udpRelayObsUrl(relayPort: Int) -> String {
        let safe = isValidPort(relayPort) ? relayPort : 10000
        return "udp://127.0.0.1:\(safe)?fifo_size=65536&overrun_nonfatal=1"
    }

    static func udpRelayFfmpegTargetUrl(relayPort: Int) -> String {
        let safe = isValidPort(relayPort) ? relayPort : 10000
        return "udp://127.0.0.1:\(safe)?pkt_size=1316"
    }
}

enum CameraLifecycleEngine {
    /// Strict truthfulness evaluation: NEVER reports `.live` without recent decoded video frames
    /// or verified playing OBS media output.
    static func evaluateState(
        hasRecentHeartbeat: Bool,
        isReceiverRunning: Bool,
        lastBytesAt: Date?,
        lastFrameAt: Date?,
        hasError: Bool,
        routingMode: ObsRoutingMode,
        obsVerification: ObsMediaVerification?,
        previouslyConnected: Bool = false,
        transportType: CameraTransportType = .srt,
        webrtcFramesDecoded: Int = 0,
        webrtcLastFrameAt: Date? = nil,
        webrtcPhoneConnected: Bool = false,
        hasActivePairingSession: Bool = false,
        now: Date = Date()
    ) -> CameraConnectionState {
        if hasError {
            return .error
        }
        if transportType == .webrtc {
            if let wf = webrtcLastFrameAt, webrtcFramesDecoded > 0, now.timeIntervalSince(wf) < 3.0 {
                return .live
            }
            if let wf = webrtcLastFrameAt, now.timeIntervalSince(wf) >= 3.0 {
                return .reconnecting
            }
            if webrtcPhoneConnected {
                return .decoding
            }
            if hasActivePairingSession {
                return .connecting
            }
            return .disconnected
        }
        if routingMode == .directObs, let v = obsVerification, v.isHealthyPlaying {
            return .live
        }
        if let lastFrameAt, now.timeIntervalSince(lastFrameAt) < 3.0 {
            return .live
        }
        if let lastBytesAt, now.timeIntervalSince(lastBytesAt) < 3.0 {
            return isReceiverRunning ? .decoding : .receiving
        }
        if isReceiverRunning {
            if let lastFrameAt, now.timeIntervalSince(lastFrameAt) >= 3.0 {
                return .reconnecting
            }
            return hasRecentHeartbeat ? .connected : .connecting
        }
        if hasRecentHeartbeat {
            return .discovered
        }
        return previouslyConnected ? .disconnected : .disconnected
    }
}

struct SystemPerformanceSnapshot: Sendable {
    let appMemoryMb: Int
    let totalRamGb: Int
    let cpuLoadOneMin: Double
}

enum SystemPerformanceMonitor {
    static func capture() -> SystemPerformanceSnapshot {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), intPtr, &count)
            }
        }
        let memMb = (kr == KERN_SUCCESS) ? Int(info.resident_size / (1024 * 1024)) : 0
        let totalGb = Int(ProcessInfo.processInfo.physicalMemory / (1024 * 1024 * 1024))
        var loads = [Double](repeating: 0, count: 3)
        _ = getloadavg(&loads, 3)
        return SystemPerformanceSnapshot(appMemoryMb: memMb, totalRamGb: totalGb, cpuLoadOneMin: loads[0])
    }
}

enum DiagnosticsExporter {
    static func formatReport(
        slots: [CameraSlot],
        conflicts: [SlotConflict],
        obsConnected: Bool,
        obsVersion: String,
        virtualCamStatus: String,
        udpActive: Bool,
        firewallSummary: String,
        perf: SystemPerformanceSnapshot,
        events: [StudioEvent]
    ) -> String {
        var lines: [String] = []
        lines.append("# OBS 4K Cam v3.1.0 — Diagnostic Report")
        lines.append("Generated: \(ISO8601DateFormatter().string(from: Date()))")
        lines.append("Host Memory: App \(perf.appMemoryMb) MB / \(perf.totalRamGb) GB RAM | LoadAvg(1m): \(String(format: "%.2f", perf.cpuLoadOneMin))")
        lines.append("Discovery UDP 9001: \(udpActive ? "Active" : "Blocked")")
        lines.append("OBS Studio: \(obsConnected ? "Connected (v\(obsVersion))" : "Disconnected")")
        lines.append("Virtual Camera Extension: \(virtualCamStatus)")
        lines.append("macOS Firewall: \(firewallSummary)")
        lines.append("")
        lines.append("## Camera Slots (\(slots.count))")
        for s in slots {
            lines.append("- CAM \(s.slotNumber) [\(s.customName)] | State=\(s.connectionState.rawValue) | Mode=\(s.routingMode.rawValue) | SRT=:\(s.srtPort) | Relay=:\(s.relayPort) | OBS_URL=\(s.effectiveObsInputUrl)")
            lines.append("  Decoder=\(s.diagnostics.decoderStatus) | OBS=\(s.diagnostics.obsSourceStatus) | DecFPS=\(String(format: "%.1f", s.diagnostics.decodedFps)) | Error=\(s.diagnostics.lastError ?? "none")")
        }
        if !conflicts.isEmpty {
            lines.append("")
            lines.append("## Conflicts")
            for c in conflicts { lines.append("- \(c.message)") }
        }
        lines.append("")
        lines.append("## Recent Events (\(min(30, events.count)))")
        for ev in events.prefix(30) {
            lines.append("- [\(ev.category)] \(ev.message)")
        }
        return lines.joined(separator: "\n")
    }
}

enum CameraTransportType: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case srt = "SRT"
    case webrtc = "WebRTC"
    var id: String { rawValue }
}

struct ObsReceiverTelemetry: Hashable, Sendable {
    let framesDecoded: Int
    let audioPacketsReceived: Int
    let audioLevel: Double
    let width: Int
    let height: Int
    let fps: Int
    let bitrateKbps: Int
    let rttMs: Int
    let packetLoss: Int
    let connectionState: String
    let updatedAt: Date?

    var isReceivingVideo: Bool {
        framesDecoded > 0 && connectionState != "disconnected"
    }

    var isReceivingAudio: Bool {
        audioPacketsReceived > 0 && connectionState != "disconnected"
    }
}

struct PairingSessionInfo: Identifiable, Hashable, Sendable {
    var id: String { token }
    let token: String
    let slotId: String
    let slotNumber: Int
    let cameraName: String
    let publicPairUrl: String
    let localPairUrl: String
    let srtDeepLink: String
    let receiverStudioUrl: String
    let receiverObsUrl: String
    let expiresAt: Date
    var status: String
    var phoneConnected: Bool
    var phoneDeviceName: String?
    var transport: CameraTransportType
    var obsTelemetry: ObsReceiverTelemetry? = nil
}

enum CloudflareTunnelUrlParser {
    static let defaultRailwayCloudUrl = "https://obs4k-signaling-production.up.railway.app"

    /// Extract an assigned trycloudflare quick-tunnel origin, rejecting api.trycloudflare.com.
    static func extractQuickTunnelOrigin(from logText: String) -> String? {
        let nsRange = NSRange(logText.startIndex..<logText.endIndex, in: logText)
        guard let regex = try? NSRegularExpression(pattern: #"https://([a-zA-Z0-9-]+)\.trycloudflare\.com"#) else {
            return nil
        }
        for match in regex.matches(in: logText, range: nsRange) {
            guard match.numberOfRanges >= 2,
                  let fullRange = Range(match.range(at: 0), in: logText),
                  let subRange = Range(match.range(at: 1), in: logText) else { continue }
            let sub = String(logText[subRange]).lowercased()
            if sub == "api" || !sub.contains("-") { continue }
            return String(logText[fullRange])
        }
        return nil
    }
}

struct WebRtcTelemetry: Hashable, Sendable {
    let width: Int
    let height: Int
    let fps: Int
    let bitrateKbps: Int
    let rttMs: Int
    let packetLoss: Int
    let framesDecoded: Int
    let connectionState: String
    let lastFrameAt: Date?
}

enum QrPairingUrlParser {
    struct ParsedQrPayload: Equatable, Sendable {
        let host: String?
        let port: Int?
        let cameraName: String?
        let token: String?
        let signalBaseUrl: String?
    }

    static func parse(_ raw: String) -> ParsedQrPayload? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let comps = URLComponents(string: trimmed) else { return nil }
        let items = Dictionary(uniqueKeysWithValues: (comps.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        if comps.scheme == "obs4kcam" {
            return ParsedQrPayload(
                host: items["host"],
                port: items["port"].flatMap(Int.init),
                cameraName: items["name"],
                token: items["token"],
                signalBaseUrl: items["signal"]
            )
        }
        if comps.scheme == "srt" {
            return ParsedQrPayload(
                host: comps.host,
                port: comps.port ?? 9000,
                cameraName: nil,
                token: nil,
                signalBaseUrl: nil
            )
        }
        if comps.scheme == "https" || comps.scheme == "http" {
            let pathParts = comps.path.split(separator: "/").map(String.init)
            var tok = items["token"]
            if tok == nil, let pIdx = pathParts.firstIndex(of: "pair"), pIdx + 1 < pathParts.count {
                tok = pathParts[pIdx + 1]
            }
            let base = "\(comps.scheme!)://\(comps.host ?? "")\(comps.port.map { ":\($0)" } ?? "")"
            return ParsedQrPayload(
                host: comps.host,
                port: nil,
                cameraName: items["name"],
                token: tok,
                signalBaseUrl: items["signal"] ?? base
            )
        }
        return nil
    }
}

enum CameraConnectionState: String, Codable, CaseIterable, Hashable, Sendable {
    case discovered = "DISCOVERED"
    case connecting = "CONNECTING"
    case connected = "CONNECTED"
    case receiving = "RECEIVING"
    case decoding = "DECODING"
    case live = "LIVE"
    case reconnecting = "RECONNECTING"
    case disconnected = "DISCONNECTED"
    case error = "ERROR"

    func label(arabic: Bool) -> String {
        switch self {
        case .discovered: return arabic ? "تم الاكتشاف" : "Discovered"
        case .connecting: return arabic ? "جاري الاتصال" : "Connecting"
        case .connected: return arabic ? "متصل شبكياً" : "Connected"
        case .receiving: return arabic ? "يستقبل SRT" : "Receiving"
        case .decoding: return arabic ? "يفك التشفير" : "Decoding"
        case .live: return arabic ? "بث فعلي LIVE" : "LIVE"
        case .reconnecting: return arabic ? "إعادة اتصال" : "Reconnecting"
        case .disconnected: return arabic ? "غير متصل" : "Disconnected"
        case .error: return arabic ? "خطأ" : "Error"
        }
    }
}

enum ObsRoutingMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case studioRelay = "studio_relay"
    case directObs = "direct_obs"
    var id: String { rawValue }
}

struct ObsMediaVerification: Hashable, Sendable {
    let inputExists: Bool
    let attachedToScene: Bool
    let sceneItemEnabled: Bool
    let mediaState: String
    let hasNonBlankFrame: Bool
    let configuredInputUrl: String

    var isHealthyPlaying: Bool {
        inputExists && attachedToScene && sceneItemEnabled &&
            (mediaState == "OBS_MEDIA_STATE_PLAYING" || hasNonBlankFrame)
    }
}

struct CameraDiagnostics: Hashable, Sendable {
    var networkStatus: String = "Idle"
    var srtStatus: String = "Stopped"
    var decoderStatus: String = "Idle"
    var obsSourceStatus: String = "Not Synced"
    var lastError: String? = nil
    var lastFrameAt: Date? = nil
    var lastBytesAt: Date? = nil
    var decodedFps: Double = 0.0
    var packetLoss: Int = 0
    var rttMs: Int = 0
    var relayPort: Int = 10000
    var effectiveObsInputUrl: String = ""
}

enum TallyState: String, Codable, Hashable, Sendable {
    case none = "NONE"
    case preview = "PREVIEW"
    case program = "PROGRAM"
}

struct ConnectedDevice: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let platform: String
    let ip: String
    let state: String
    let srtPort: Int
    let resolution: String
    let fps: Int
    let mbps: Double
    let quality: String
    let rttMs: Int
    let batteryPct: Int
    let tempC: Double
    let audioDb: Int
    let audioMuted: Bool
    let codec: String
    let lastSeen: Date
    var tally: TallyState

    init(
        id: String,
        name: String,
        platform: String,
        ip: String,
        state: String,
        srtPort: Int,
        resolution: String,
        fps: Int,
        mbps: Double,
        quality: String,
        rttMs: Int,
        batteryPct: Int,
        tempC: Double = 0.0,
        audioDb: Int = -60,
        audioMuted: Bool = false,
        codec: String = "HEVC",
        lastSeen: Date = Date(),
        tally: TallyState = .none
    ) {
        self.id = id
        self.name = name
        self.platform = platform
        self.ip = ip
        self.state = state
        self.srtPort = srtPort
        self.resolution = resolution
        self.fps = fps
        self.mbps = mbps
        self.quality = quality
        self.rttMs = rttMs
        self.batteryPct = batteryPct
        self.tempC = tempC
        self.audioDb = audioDb
        self.audioMuted = audioMuted
        self.codec = codec
        self.lastSeen = lastSeen
        self.tally = tally
    }

    var obsInputName: String {
        srtPort == 9000 ? "OBS 4K Cam (SRT)" : "OBS 4K Cam - \(name) (SRT)"
    }
}

struct RemoteOperatorCommand: Identifiable, Hashable, Sendable {
    let id: Int
    let payload: String
    let createdAt: Date
}

enum RemoteCommandBuilder {
    private static func clean(_ text: String) -> String {
        text.replacingOccurrences(of: "|", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func rename(_ name: String) -> String {
        let safe = clean(name)
        return "RENAME:\(safe.isEmpty ? "Camera" : safe)"
    }

    static func setVideo(resolution: String, fps: Int, bitrateMbps: Int, codec: String) -> String {
        "SET_VIDEO:\(clean(resolution)):\(fps):\(bitrateMbps):\(clean(codec))"
    }

    static func setPort(_ port: Int) -> String {
        "SET_PORT:\(SrtUrlBuilder.isValidPort(port) ? port : 9000)"
    }

    static func setMute(_ muted: Bool) -> String {
        "SET_MUTE:\(muted ? 1 : 0)"
    }

    static func startStream() -> String { "START_STREAM" }
    static func stopStream() -> String { "STOP_STREAM" }
    static func reconnect() -> String { "RECONNECT" }
}

struct TelemetryPoint: Identifiable, Hashable, Sendable {
    let id: UUID
    let timestamp: Date
    let mbps: Double
    let fps: Int
    let rttMs: Int

    init(id: UUID = UUID(), timestamp: Date = Date(), mbps: Double, fps: Int, rttMs: Int) {
        self.id = id
        self.timestamp = timestamp
        self.mbps = mbps
        self.fps = fps
        self.rttMs = rttMs
    }
}

struct AudioChannelState: Hashable, Sendable {
    var volumeDb: Double = 0.0
    var isMuted: Bool = false
    var syncOffsetMs: Int = 0
    var liveLevelDb: Int = -60
    var lastAudibleAt: Date? = nil
    var dropoutDetected: Bool = false

    func computeDropout(isLive: Bool, remoteMuted: Bool, now: Date = Date(), thresholdSeconds: TimeInterval = 6.0) -> Bool {
        guard isLive, !isMuted, !remoteMuted else { return false }
        if liveLevelDb > -55 { return false }
        guard let lastAudibleAt else { return false }
        return now.timeIntervalSince(lastAudibleAt) >= thresholdSeconds
    }
}

enum PreviewPipelineMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case obsLiveFrame = "obs"
    case directSrt = "srt"
    var id: String { rawValue }
}

enum VideoWallLayout: String, CaseIterable, Identifiable, Sendable {
    case grid2x2
    case grid3x3
    case solo
    var id: String { rawValue }
}

struct CameraSlot: Identifiable, Hashable, Sendable {
    let id: String
    let slotNumber: Int
    var customName: String
    var srtPort: Int
    var latencyMs: Int
    var assignedDeviceId: String?
    var device: ConnectedDevice?
    var tally: TallyState
    var audio: AudioChannelState
    var telemetryHistory: [TelemetryPoint]
    var previewMode: PreviewPipelineMode
    var streamUrlOverride: String?
    var routingMode: ObsRoutingMode = .studioRelay
    var connectionState: CameraConnectionState = .disconnected
    var diagnostics: CameraDiagnostics = CameraDiagnostics()
    var obsVerification: ObsMediaVerification? = nil
    var transportType: CameraTransportType = .srt
    var activePairingToken: String? = nil
    var webrtcReceiverUrl: String? = nil
    var obsBrowserReceiverUrl: String? = nil
    var webrtcStats: WebRtcTelemetry? = nil
    var obsTelemetry: ObsReceiverTelemetry? = nil
    var obsBoundInputName: String? = nil

    var relayPort: Int {
        SrtUrlBuilder.relayPort(forSrtPort: srtPort)
    }

    var obsSceneName: String {
        "CAM \(slotNumber) — \(customName)"
    }

    var obsInputName: String {
        if transportType == .webrtc {
            return "CAM \(slotNumber) — \(customName)"
        }
        if slotNumber == 1 && srtPort == 9000 {
            return "OBS 4K Cam (SRT)"
        }
        return "OBS 4K Cam \(slotNumber) - \(customName) (SRT)"
    }

    var effectiveObsInputUrl: String {
        if transportType == .webrtc {
            return obsBrowserReceiverUrl ?? ""
        }
        switch routingMode {
        case .studioRelay:
            return SrtUrlBuilder.udpRelayObsUrl(relayPort: relayPort)
        case .directObs:
            return SrtUrlBuilder.listenerUrl(port: srtPort, latencyMs: latencyMs)
        }
    }

    var isConnected: Bool {
        connectionState == .connected || connectionState == .receiving ||
            connectionState == .decoding || connectionState == .live
    }
}

struct SlotConflict: Identifiable, Hashable, Sendable {
    let id: String
    let slotIds: [String]
    let message: String
}

enum CameraRegistryValidator {
    static func detectConflicts(slots: [CameraSlot]) -> [SlotConflict] {
        var conflicts: [SlotConflict] = []

        for slot in slots where !(1024...65535).contains(slot.srtPort) {
            conflicts.append(
                SlotConflict(
                    id: "bad-port-\(slot.id)",
                    slotIds: [slot.id],
                    message: "\(slot.customName): invalid SRT port \(slot.srtPort) (must be 1024–65535)"
                )
            )
        }

        let byPort = Dictionary(grouping: slots, by: \.srtPort)
        for (port, group) in byPort where group.count > 1 {
            let names = group.map(\.customName).joined(separator: ", ")
            conflicts.append(
                SlotConflict(
                    id: "dup-port-\(port)",
                    slotIds: group.map(\.id),
                    message: "Port conflict \(port) shared by: \(names)"
                )
            )
        }

        let assigned = slots.filter { ($0.assignedDeviceId ?? "").isEmpty == false }
        let byDevice = Dictionary(grouping: assigned, by: { $0.assignedDeviceId ?? "" })
        for (devId, group) in byDevice where !devId.isEmpty && group.count > 1 {
            let names = group.map(\.customName).joined(separator: ", ")
            conflicts.append(
                SlotConflict(
                    id: "dup-dev-\(devId)",
                    slotIds: group.map(\.id),
                    message: "Device \(devId) bound to multiple slots: \(names)"
                )
            )
        }

        return conflicts.sorted { $0.id < $1.id }
    }
}

struct StudioEvent: Identifiable, Hashable, Sendable {
    let id: UUID
    let timestamp: Date
    let category: String
    let message: String
    let isError: Bool

    init(id: UUID = UUID(), timestamp: Date = Date(), category: String, message: String, isError: Bool = false) {
        self.id = id
        self.timestamp = timestamp
        self.category = category
        self.message = message
        self.isError = isError
    }
}

enum HeartbeatProtocol {
    static let heartbeatPrefix = "OBS4K_HEARTBEAT|"
    static let tallyPrefix = "OBS4K_TALLY|"

    static func parseHeartbeat(_ raw: String, senderIP: String, now: Date = Date()) -> ConnectedDevice? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(heartbeatPrefix) else { return nil }
        let parts = trimmed.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 12,
              !parts[1].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        let deviceId = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        let rawName = parts[2].trimmingCharacters(in: .whitespacesAndNewlines)
        let name = rawName.isEmpty ? deviceId : rawName
        let platform = parts[3].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Mobile" : parts[3]
        let state = parts[4].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "IDLE" : parts[4]
        let srtPort = Int(parts[5]) ?? 9000
        guard SrtUrlBuilder.isValidPort(srtPort) else { return nil }
        let resolution = parts[6].isEmpty ? "-" : parts[6]
        let fps = Int(parts[7]) ?? 30
        let mbps = Double(parts[8]) ?? 0.0
        let quality = parts[9].isEmpty ? "OFFLINE" : parts[9]
        let rttMs = Int(parts[10]) ?? 0
        let batteryPct = min(100, max(0, Int(parts[11]) ?? 100))

        let tempC = parts.count > 12 ? (Double(parts[12]) ?? 0.0) : 0.0
        let audioDb = parts.count > 13 ? (Int(parts[13]) ?? -60) : -60
        let audioMuted = parts.count > 14 ? (parts[14] == "1") : false
        let codec = parts.count > 15 && !parts[15].isEmpty ? parts[15] : "HEVC"

        return ConnectedDevice(
            id: deviceId,
            name: name,
            platform: platform,
            ip: senderIP,
            state: state,
            srtPort: srtPort,
            resolution: resolution,
            fps: fps,
            mbps: mbps,
            quality: quality,
            rttMs: rttMs,
            batteryPct: batteryPct,
            tempC: tempC,
            audioDb: audioDb,
            audioMuted: audioMuted,
            codec: codec,
            lastSeen: now,
            tally: .none
        )
    }

    static func formatTallyReply(
        tally: TallyState,
        obsStreaming: Bool,
        obsRecording: Bool,
        commandId: Int? = nil,
        commandPayload: String? = nil
    ) -> String {
        let base = "\(tallyPrefix)\(tally.rawValue)|\(obsStreaming ? 1 : 0)|\(obsRecording ? 1 : 0)"
        if let commandId, let commandPayload, !commandPayload.isEmpty {
            let safePayload = commandPayload.replacingOccurrences(of: "|", with: "-")
            return "\(base)|\(commandId)|\(safePayload)"
        }
        return base
    }

    static func parseTallyReply(_ raw: String) -> (
        tally: TallyState,
        obsStreaming: Bool,
        obsRecording: Bool,
        commandId: Int?,
        commandPayload: String?
    )? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(tallyPrefix) else { return nil }
        let parts = trimmed.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 4, let tally = TallyState(rawValue: parts[1]) else { return nil }
        let cmdId = parts.count >= 6 ? Int(parts[4]) : nil
        let cmdPayload = (parts.count >= 6 && !parts[5].isEmpty) ? parts[5] : nil
        return (tally, parts[2] == "1", parts[3] == "1", cmdId, cmdPayload)
    }
}

enum MultiCamPortAllocator {
    static func nextAvailablePort(basePort: Int = 9000, usedPorts: Set<Int>) -> Int {
        var candidate = (1024...65530).contains(basePort) ? basePort : 9000
        while candidate <= 65530 {
            if !usedPorts.contains(candidate) {
                return candidate
            }
            candidate += 2
        }
        return 9000
    }

    static func pruneStaleDevices(
        _ devices: [ConnectedDevice],
        now: Date = Date(),
        timeoutSeconds: TimeInterval = 10.0
    ) -> [ConnectedDevice] {
        devices.filter { now.timeIntervalSince($0.lastSeen) <= timeoutSeconds }
    }
}

enum DiscoveryProtocol {
    static let discoverMessage = "OBS4K_DISCOVER"
    static let responsePrefix = "OBS4K_HOST|"

    static func formatReply(hostIp: String, srtPort: Int, hostName: String) -> String {
        let cleanName = hostName.replacingOccurrences(of: "|", with: "-")
        return "\(responsePrefix)\(hostIp)|\(srtPort)|\(cleanName)"
    }

    static func parseReply(_ raw: String) -> (ip: String, port: Int, hostName: String)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(responsePrefix) else { return nil }
        let parts = trimmed.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 3, !parts[1].isEmpty else { return nil }
        let port = Int(parts[2]) ?? 9000
        let hostName = parts.count > 3 && !parts[3].isEmpty ? parts[3] : "Mac OBS"
        return (parts[1], port, hostName)
    }
}

enum ObsAuthHelper {
    static func computeAuthResponse(password: String, salt: String, challenge: String) -> String {
        let secretDigest = SHA256.hash(data: Data((password + salt).utf8))
        let base64Secret = Data(secretDigest).base64EncodedString()
        let authDigest = SHA256.hash(data: Data((base64Secret + challenge).utf8))
        return Data(authDigest).base64EncodedString()
    }
}

enum PortChecker {
    static func isUdpPortBindable(_ port: Int) -> Bool {
        guard (1...65535).contains(port) else { return false }
        let sock = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard sock >= 0 else { return false }
        defer { close(sock) }

        var yes: Int32 = 1
        setsockopt(sock, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = UInt16(port).bigEndian
        addr.sin_addr.s_addr = INADDR_ANY.bigEndian

        return withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                bind(sock, sa, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
            }
        }
    }
}

enum FirewallChecker {
    static func readGlobalFirewallSummary() -> String {
        let exe = "/usr/libexec/ApplicationFirewall/socketfilterfw"
        guard FileManager.default.isExecutableFile(atPath: exe) else {
            return "Unknown"
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: exe)
        process.arguments = ["--getglobalstate"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
            process.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? "Unknown"
        } catch {
            return "Unavailable"
        }
    }
}
