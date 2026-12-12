import AVFoundation
import Foundation
import HaishinKit
import SRTHaishinKit
import SwiftUI
import UIKit
import VideoToolbox

enum StreamResolution: String, CaseIterable, Identifiable {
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

enum StreamCodecOption: String, CaseIterable, Identifiable {
    case hevc = "HEVC"
    case h264 = "H264"

    var id: String { rawValue }
    var displayName: String { self == .hevc ? "HEVC (H.265)" : "H.264" }
}

@MainActor
final class StreamManager: ObservableObject {
    @AppStorage("host_ip") var hostIp: String = ""
    @AppStorage("port") var port: Int = 9000
    @AppStorage("resolution") var resolutionRaw: String = StreamResolution.uhd4k.rawValue
    @AppStorage("fps") var fps: Int = 30
    @AppStorage("codec") var codecRaw: String = StreamCodecOption.hevc.rawValue
    @AppStorage("bitrate_mbps") var bitrateMbps: Int = 16
    @AppStorage("latency_ms") var latencyMs: Int = 50
    @AppStorage("audio_enabled") var audioEnabled: Bool = false

    @Published var isStreaming = false
    @Published var isConnecting = false
    @Published var isTorchOn = false
    @Published var isFrontCamera = false
    @Published var statusMessage = "جاهز للبث"
    @Published var statsLine = "3840x2160 • 30fps • HEVC"
    @Published var isError = false

    let mixer = MediaMixer()
    let previewView = MTHKView(frame: .zero)

    private var connection: SRTConnection?
    private var stream: SRTStream?
    private var statsTask: Task<Void, Never>?
    private var lastBytesSent: UInt64 = 0

    var resolution: StreamResolution {
        get { StreamResolution(rawValue: resolutionRaw) ?? .uhd4k }
        set { resolutionRaw = newValue.rawValue }
    }

    var codec: StreamCodecOption {
        get { StreamCodecOption(rawValue: codecRaw) ?? .hevc }
        set { codecRaw = newValue.rawValue }
    }

    func setupCamera() async {
        let camGranted = await AVCaptureDevice.requestAccess(for: .video)
        guard camGranted else {
            isError = true
            statusMessage = "يرجى السماح بصلاحية الكاميرا"
            return
        }

        if audioEnabled {
            _ = await AVCaptureDevice.requestAccess(for: .audio)
        }

        await mixer.addOutput(previewView)
        await configureCaptureSession()
        await mixer.startCapturing()

        if hostIp.isEmpty {
            await discoverObs(autoStart: false)
        }
    }

    func configureCaptureSession() async {
        let position: AVCaptureDevice.Position = isFrontCamera ? .front : .back
        let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position)
            ?? AVCaptureDevice.default(for: .video)

        let targetPreset: AVCaptureSession.Preset = (position == .front && resolution == .uhd4k)
            ? .hd1920x1080
            : resolution.preset

        await mixer.setSessionPreset(targetPreset)
        await mixer.setVideoOrientation(currentVideoOrientation())
        try? await mixer.setFrameRate(Float64(fps))

        do {
            try await mixer.attachVideo(device, track: 0)
        } catch {
            isError = true
            statusMessage = "تعذر تشغيل الكاميرا: \(error.localizedDescription)"
            return
        }

        if audioEnabled, let mic = AVCaptureDevice.default(for: .audio) {
            try? await mixer.attachAudio(mic, track: 0)
        } else {
            try? await mixer.attachAudio(nil, track: 0)
        }

        let size = (position == .front && resolution == .uhd4k) ? StreamResolution.hd1080.size : resolution.size
        statsLine = "\(Int(size.width))x\(Int(size.height)) • \(fps)fps • \(codec.rawValue)"
    }

    func discoverObs(autoStart: Bool) async {
        isError = false
        statusMessage = "جاري البحث عن OBS…"
        let result = await ObsDiscovery.findObsHost()
        if let found = result.ip, !found.isEmpty {
            hostIp = found
            if let discoveredPort = result.port {
                port = discoveredPort
            }
            let name = result.hostName ?? found
            statusMessage = "تم العثور على \(name) (\(found))"
            if autoStart && !isStreaming {
                await startStreaming()
            }
        } else {
            isError = true
            let local = result.localIps.first ?? "-"
            statusMessage = "لم يُعثر على OBS (IP الهاتف: \(local))"
        }
    }

    func toggleStreaming() async {
        if isStreaming || isConnecting {
            await stopStreaming()
        } else {
            await startStreaming()
        }
    }

    func startStreaming() async {
        if hostIp.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            await discoverObs(autoStart: true)
            return
        }

        isError = false
        isConnecting = true
        statusMessage = "جاري الاتصال بـ \(hostIp)…"

        await configureCaptureSession()

        let conn = SRTConnection()
        let srtStream = SRTStream(connection: conn)
        self.connection = conn
        self.stream = srtStream

        let targetSize = (isFrontCamera && resolution == .uhd4k) ? StreamResolution.hd1080.size : resolution.size
        let profile = codec == .hevc
            ? (kVTProfileLevel_HEVC_Main_AutoLevel as String)
            : (kVTProfileLevel_H264_High_AutoLevel as String)

        let videoSettings = VideoCodecSettings(
            videoSize: targetSize,
            bitRate: bitrateMbps * 1_000_000,
            profileLevel: profile,
            scalingMode: .trim,
            bitRateMode: .average,
            maxKeyFrameIntervalDuration: 1,
            allowFrameReordering: false,
            isLowLatencyRateControlEnabled: true,
            isHardwareAcceleratedEnabled: true,
            expectedFrameRate: Double(fps),
            codec: codec == .hevc ? .hevc : .h264
        )

        do {
            await srtStream.setExpectedMedias(audioEnabled ? [.video, .audio] : [.video])
            try await srtStream.setVideoSettings(videoSettings)
            if audioEnabled {
                try await srtStream.setAudioSettings(AudioCodecSettings(bitRate: 128_000))
            }

            let urlString = "srt://\(hostIp):\(port)?latency=\(latencyMs * 1000)"
            try await conn.connect(URL(string: urlString))
            await mixer.addOutput(srtStream)
            await srtStream.publish()

            isConnecting = false
            isStreaming = true
            statusMessage = "LIVE • \(Int(targetSize.width))x\(Int(targetSize.height)) \(codec.rawValue)"
            startStatsLoop()
        } catch {
            await stopStreaming()
            isError = true
            statusMessage = "فشل الاتصال: \(error.localizedDescription)"
        }
    }

    func stopStreaming() async {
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
        if !isError {
            statusMessage = "جاهز للبث"
        }
    }

    func switchCamera() async {
        isFrontCamera.toggle()
        isTorchOn = false
        await configureCaptureSession()
    }

    func toggleTorch() async {
        guard !isFrontCamera else { return }
        isTorchOn.toggle()
        await mixer.setTorchEnabled(isTorchOn)
    }

    private func startStatsLoop() {
        statsTask?.cancel()
        lastBytesSent = 0
        statsTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let conn = self.connection, self.isStreaming else { break }
                if let perf = await conn.performanceData {
                    let delta = perf.byteSentTotal >= self.lastBytesSent ? (perf.byteSentTotal - self.lastBytesSent) : 0
                    self.lastBytesSent = perf.byteSentTotal
                    let mbps = Double(delta * 8) / 1_000_000.0
                    let size = (self.isFrontCamera && self.resolution == .uhd4k)
                        ? StreamResolution.hd1080.size
                        : self.resolution.size
                    self.statsLine = String(
                        format: "%dx%d • %dfps • %.1f Mbps",
                        Int(size.width),
                        Int(size.height),
                        self.fps,
                        mbps
                    )
                }
            }
        }
    }

    private func currentVideoOrientation() -> AVCaptureVideoOrientation {
        let orientation = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?.interfaceOrientation
        return orientation == .landscapeLeft ? .landscapeLeft : .landscapeRight
    }
}
