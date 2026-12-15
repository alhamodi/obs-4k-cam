import AVFoundation
import Foundation

enum StreamResolution: String, CaseIterable, Identifiable, Codable {
    case uhd4k = "4K"
    case hd1080 = "1080p"
    case hd720 = "720p"

    var id: String { rawValue }

    var size: CGSize {
        switch self {
        case .uhd4k: return CGSize(width: 3840, height: 2160)
        case .hd1080: return CGSize(width: 1920, height: 1080)
        case .hd720: return CGSize(width: 1280, height: 720)
        }
    }

    var preset: AVCaptureSession.Preset {
        switch self {
        case .uhd4k: return .hd4K3840x2160
        case .hd1080: return .hd1920x1080
        case .hd720: return .hd1280x720
        }
    }
}

enum StreamCodecOption: String, CaseIterable, Identifiable, Codable {
    case hevc = "HEVC"
    case h264 = "H264"

    var id: String { rawValue }
    var displayName: String { self == .hevc ? "HEVC (H.265)" : "H.264" }
}

enum SrtConnectionMode: String, CaseIterable, Identifiable, Codable {
    case caller = "caller"
    case listener = "listener"

    var id: String { rawValue }
    var displayName: String { self == .caller ? "Caller → OBS" : "Listener (OBS Pull)" }
}

enum ConnectionQuality: String {
    case excellent
    case good
    case fair
    case poor
    case offline

    func label(arabic: Bool) -> String {
        switch self {
        case .excellent: return arabic ? "ممتاز" : "EXCELLENT"
        case .good: return arabic ? "جيد" : "GOOD"
        case .fair: return arabic ? "متوسط" : "FAIR"
        case .poor: return arabic ? "ضعيف" : "POOR"
        case .offline: return arabic ? "جاهز" : "IDLE"
        }
    }
}

enum AppThemePreference: String, CaseIterable, Identifiable {
    case dark
    case light
    case system
    var id: String { rawValue }
}

enum AppLanguagePreference: String, CaseIterable, Identifiable {
    case arabic = "ar"
    case english = "en"
    var id: String { rawValue }
}

struct StreamProfile: Identifiable, Codable, Equatable {
    var id: String = UUID().uuidString
    var name: String
    var hostIp: String = ""
    var port: Int = 9000
    var srtMode: SrtConnectionMode = .caller
    var resolution: StreamResolution = .uhd4k
    var fps: Int = 30
    var codec: StreamCodecOption = .hevc
    var bitrateMbps: Int = 16
    var latencyMs: Int = 50
    var audioEnabled: Bool = false
    var stabilizationEnabled: Bool = true

    static func builtInPresets() -> [StreamProfile] {
        [
            StreamProfile(
                id: "preset-obs-4k30",
                name: "OBS 4K30 Studio (HEVC)",
                resolution: .uhd4k,
                fps: 30,
                codec: .hevc,
                bitrateMbps: 16,
                latencyMs: 50,
                audioEnabled: false
            ),
            StreamProfile(
                id: "preset-obs-1080p60",
                name: "OBS 1080p60 Smooth (HEVC)",
                resolution: .hd1080,
                fps: 60,
                codec: .hevc,
                bitrateMbps: 12,
                latencyMs: 50,
                audioEnabled: false
            ),
            StreamProfile(
                id: "preset-obs-720p30",
                name: "OBS 720p30 Reliable (H.264)",
                resolution: .hd720,
                fps: 30,
                codec: .h264,
                bitrateMbps: 6,
                latencyMs: 120,
                audioEnabled: false
            )
        ]
    }
}

struct StreamSessionRecord: Identifiable, Codable {
    var id: String = UUID().uuidString
    var startedAt: Date
    var durationSeconds: Int
    var profileName: String
    var target: String
    var resolutionLabel: String
    var fps: Int
    var codec: String
    var avgMbps: Double
    var reconnectCount: Int
    var endReason: String
}

struct CameraCapabilities {
    var hasCamera: Bool = true
    var supportedResolutions: Set<StreamResolution> = [.hd1080, .hd720]
    var supportedFpsByResolution: [StreamResolution: Set<Int>] = [:]
    var minZoom: CGFloat = 1.0
    var maxZoom: CGFloat = 1.0
    var minExposureBias: Float = -2.0
    var maxExposureBias: Float = 2.0
    var supportsTorch: Bool = false

    func supportedFps(for resolution: StreamResolution) -> Set<Int> {
        supportedFpsByResolution[resolution] ?? []
    }
}

enum StreamConfigValidator {
    static func isValidHost(_ host: String) -> Bool {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(" "), !trimmed.contains("..") else { return false }
        return trimmed.range(of: "^[a-zA-Z0-9.-]+$", options: .regularExpression) != nil
    }

    static func validate(profile: StreamProfile, passphrase: String) -> String? {
        if profile.srtMode == .caller && !isValidHost(profile.hostIp) {
            return "INVALID_HOST"
        }
        if !(1...65535).contains(profile.port) {
            return "INVALID_PORT"
        }
        if !(20...2000).contains(profile.latencyMs) {
            return "INVALID_LATENCY"
        }
        if !(2...50).contains(profile.bitrateMbps) {
            return "INVALID_BITRATE"
        }
        if !passphrase.isEmpty && !(10...79).contains(passphrase.count) {
            return "INVALID_PASSPHRASE"
        }
        return nil
    }

    static func buildSrtUrl(profile: StreamProfile, passphrase: String) -> URL? {
        let host = profile.srtMode == .listener ? "0.0.0.0" : profile.hostIp.trimmingCharacters(in: .whitespacesAndNewlines)
        var components = URLComponents()
        components.scheme = "srt"
        components.host = host
        components.port = profile.port
        var items = [
            URLQueryItem(name: "mode", value: profile.srtMode.rawValue),
            URLQueryItem(name: "latency", value: String(profile.latencyMs))
        ]
        if (10...79).contains(passphrase.count) {
            items.append(URLQueryItem(name: "passphrase", value: passphrase))
        }
        components.queryItems = items
        return components.url
    }
}

struct QrPairingPayload: Equatable, Sendable {
    let host: String?
    let port: Int?
    let cameraName: String?
    let token: String?
    let signalBaseUrl: String?
}

enum QrPairingParser {
    static func parse(_ raw: String) -> QrPairingPayload? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let comps = URLComponents(string: trimmed) else { return nil }
        let items = Dictionary(
            (comps.queryItems ?? []).map { ($0.name, $0.value ?? "") },
            uniquingKeysWith: { first, _ in first }
        )
        let scheme = comps.scheme?.lowercased()
        if scheme == "srt" {
            guard let host = comps.host, !host.isEmpty else { return nil }
            let port = comps.port.flatMap { (1...65535).contains($0) ? $0 : nil }
            return QrPairingPayload(host: host, port: port, cameraName: nil, token: nil, signalBaseUrl: nil)
        }
        if scheme == "obs4kcam" {
            let host = items["host"].flatMap { $0.isEmpty ? nil : $0 }
            let port = items["port"].flatMap(Int.init).flatMap { (1...65535).contains($0) ? $0 : nil }
            let name = items["name"].flatMap { $0.isEmpty ? nil : $0 }
            let token = items["token"].flatMap { $0.isEmpty ? nil : $0 }
            let signal = items["signal"].flatMap { $0.isEmpty ? nil : $0 }
            guard host != nil || port != nil || token != nil else { return nil }
            return QrPairingPayload(host: host, port: port, cameraName: name, token: token, signalBaseUrl: signal)
        }
        if scheme == "https" || scheme == "http" {
            var token = items["token"].flatMap { $0.isEmpty ? nil : $0 }
            if token == nil {
                let segs = comps.path.split(separator: "/").map(String.init)
                if let pairIdx = segs.firstIndex(of: "pair"), pairIdx + 1 < segs.count {
                    token = segs[pairIdx + 1]
                }
            }
            let host = items["host"].flatMap { $0.isEmpty ? nil : $0 }
            let port = items["port"].flatMap(Int.init).flatMap { (1...65535).contains($0) ? $0 : nil }
            let name = items["name"].flatMap { $0.isEmpty ? nil : $0 }
            let explicitSignal = items["signal"].flatMap { $0.isEmpty ? nil : $0 }
            let defaultSignal = (token != nil && comps.host != nil) ? "\(scheme ?? "https")://\(comps.host!)\(comps.port.map { ":\($0)" } ?? "")" : nil
            let signal = explicitSignal ?? defaultSignal
            guard token != nil || host != nil else { return nil }
            return QrPairingPayload(host: host, port: port, cameraName: name, token: token, signalBaseUrl: signal)
        }
        return nil
    }
}
