import AppKit
import Foundation

enum FfmpegLocator {
    static func resolvePath() -> String? {
        let candidates = [
            "/opt/homebrew/bin/ffmpeg",
            "/usr/local/bin/ffmpeg",
            "/usr/bin/ffmpeg"
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}

enum JpegFrameScanner {
    static let maxBufferBytes = 4 * 1024 * 1024

    static func extractJpegFrames(from buffer: inout Data) -> [Data] {
        var frames: [Data] = []
        if buffer.count > maxBufferBytes {
            buffer.removeFirst(buffer.count - 512 * 1024)
        }

        let soi: [UInt8] = [0xFF, 0xD8]
        let eoi: [UInt8] = [0xFF, 0xD9]

        while let startRange = buffer.range(of: Data(soi)) {
            if startRange.lowerBound > buffer.startIndex {
                buffer.removeSubrange(buffer.startIndex..<startRange.lowerBound)
            }
            guard buffer.count >= 4,
                  let endRange = buffer.range(of: Data(eoi), in: buffer.index(buffer.startIndex, offsetBy: 2)..<buffer.endIndex) else {
                break
            }
            let frameEnd = endRange.upperBound
            let frameData = Data(buffer[buffer.startIndex..<frameEnd])
            frames.append(frameData)
            buffer.removeSubrange(buffer.startIndex..<frameEnd)
        }

        return frames
    }
}

final class SrtStreamPreviewReceiver: @unchecked Sendable {
    let slotId: String
    let port: Int
    let latencyMs: Int
    let enableObsRelay: Bool
    let relayPort: Int
    let virtualCameraIndex: Int?

    private let queue = DispatchQueue(label: "com.obscam.mac.srt-ingest")
    private let lock = NSLock()
    private var process: Process?
    private var stdoutPipe: Pipe?
    private var stderrPipe: Pipe?
    private var frameBuffer = Data()
    private var frameTimestamps: [Date] = []
    private var isStopped = false

    var onFrame: (@Sendable (Data, Double, Date) -> Void)?
    var onError: (@Sendable (String) -> Void)?
    var onStarted: (@Sendable (Bool) -> Void)?
    var onStopped: (@Sendable () -> Void)?

    init(
        slotId: String,
        port: Int,
        latencyMs: Int = 50,
        enableObsRelay: Bool = true,
        relayPort: Int? = nil,
        virtualCameraIndex: Int? = nil
    ) {
        self.slotId = slotId
        self.port = port
        self.latencyMs = latencyMs
        self.enableObsRelay = enableObsRelay
        self.relayPort = relayPort ?? SrtUrlBuilder.relayPort(forSrtPort: port)
        self.virtualCameraIndex = virtualCameraIndex
    }

    deinit {
        stop()
    }

    func start(fps: Int = 15, targetWidth: Int = 640) {
        queue.async { [weak self] in
            self?.startOnQueue(fps: fps, targetWidth: targetWidth)
        }
    }

    private func startOnQueue(fps: Int, targetWidth: Int) {
        lock.lock()
        let alreadyRunning = (process?.isRunning == true)
        lock.unlock()
        if alreadyRunning { return }

        guard let ffmpegPath = FfmpegLocator.resolvePath() else {
            onError?("ffmpeg not found for SRT Ingest & VideoToolbox decoding")
            onStarted?(false)
            return
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: ffmpegPath)
        let srtInput = SrtUrlBuilder.listenerUrl(port: port, latencyMs: latencyMs)

        var args = [
            "-nostdin",
            "-hide_banner",
            "-loglevel", "error",
            "-hwaccel", "videotoolbox",
            "-fflags", "nobuffer",
            "-flags", "low_delay",
            "-analyzeduration", "2000000",
            "-probesize", "2000000",
            "-i", srtInput,
            "-map", "0:v:0",
            "-vf", "scale=\(targetWidth):-2",
            "-r", "\(fps)",
            "-f", "image2pipe",
            "-vcodec", "mjpeg",
            "-q:v", "6",
            "-flush_packets", "1",
            "pipe:1"
        ]

        if enableObsRelay {
            let relayTarget = SrtUrlBuilder.udpRelayFfmpegTargetUrl(relayPort: relayPort)
            args.append(contentsOf: [
                "-map", "0:v:0",
                "-map", "0:a?",
                "-c", "copy",
                "-f", "mpegts",
                relayTarget
            ])
        }
        proc.arguments = args

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            self?.ingestChunk(chunk)
        }

        errPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            if let text = String(data: chunk, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !text.isEmpty {
                self?.onError?(text)
            }
        }

        proc.terminationHandler = { [weak self] _ in
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil
            self?.lock.lock()
            self?.process = nil
            self?.lock.unlock()
            self?.onStopped?()
        }

        lock.lock()
        isStopped = false
        process = proc
        stdoutPipe = outPipe
        stderrPipe = errPipe
        frameBuffer.removeAll()
        lock.unlock()

        do {
            try proc.run()
            onStarted?(true)
        } catch {
            onError?("Failed to launch ffmpeg Ingest/Relay: \(error.localizedDescription)")
            onStarted?(false)
        }
    }

    private func ingestChunk(_ chunk: Data) {
        lock.lock()
        guard !isStopped else {
            lock.unlock()
            return
        }
        frameBuffer.append(chunk)
        let extracted = JpegFrameScanner.extractJpegFrames(from: &frameBuffer)
        let now = Date()
        for _ in extracted {
            frameTimestamps.append(now)
        }
        frameTimestamps.removeAll { now.timeIntervalSince($0) > 2.0 }
        let measuredFps = Double(frameTimestamps.count) / 2.0
        let vcamIdx = virtualCameraIndex
        lock.unlock()

        if let latest = extracted.last {
            if let vcamIdx, (1...4).contains(vcamIdx) {
                _ = DirectSRTFrameBridge.writeImage(cameraIndex: vcamIdx, imageData: latest)
            }
            onFrame?(latest, measuredFps, now)
        }
    }

    func stop() {
        lock.lock()
        isStopped = true
        let proc = process
        let out = stdoutPipe
        let err = stderrPipe
        let vcamIdx = virtualCameraIndex
        process = nil
        stdoutPipe = nil
        stderrPipe = nil
        frameBuffer.removeAll()
        frameTimestamps.removeAll()
        lock.unlock()

        out?.fileHandleForReading.readabilityHandler = nil
        err?.fileHandleForReading.readabilityHandler = nil
        if let proc, proc.isRunning {
            proc.terminate()
        }
        if let vcamIdx, (1...4).contains(vcamIdx) {
            DirectSRTFrameBridge.clear(cameraIndex: vcamIdx)
        }
    }
}

@MainActor
final class SrtVideoPreviewManager: ObservableObject {
    @Published var liveFrames: [String: NSImage] = [:]
    @Published var measuredFpsBySlot: [String: Double] = [:]
    @Published var decoderErrors: [String: String] = [:]
    @Published var runningSlotIds: Set<String> = []
    @Published var lastFrameAtBySlot: [String: Date] = [:]

    private var receivers: [String: SrtStreamPreviewReceiver] = [:]

    deinit {
        for receiver in receivers.values {
            receiver.stop()
        }
    }

    func startReceiver(
        slotId: String,
        slotNumber: Int,
        port: Int,
        latencyMs: Int,
        enableObsRelay: Bool
    ) {
        if let existing = receivers[slotId],
           existing.port == port,
           existing.latencyMs == latencyMs,
           existing.enableObsRelay == enableObsRelay {
            return
        }
        receivers[slotId]?.stop()

        let vcamIdx = (1...4).contains(slotNumber) ? slotNumber : nil
        let receiver = SrtStreamPreviewReceiver(
            slotId: slotId,
            port: port,
            latencyMs: latencyMs,
            enableObsRelay: enableObsRelay,
            relayPort: SrtUrlBuilder.relayPort(forSrtPort: port),
            virtualCameraIndex: vcamIdx
        )
        receiver.onStarted = { [weak self] ok in
            Task { @MainActor in
                if ok {
                    self?.runningSlotIds.insert(slotId)
                } else {
                    self?.runningSlotIds.remove(slotId)
                }
            }
        }
        receiver.onStopped = { [weak self] in
            Task { @MainActor in
                self?.runningSlotIds.remove(slotId)
            }
        }
        receiver.onFrame = { [weak self] data, fps, timestamp in
            guard let img = NSImage(data: data) else { return }
            Task { @MainActor in
                self?.liveFrames[slotId] = img
                self?.measuredFpsBySlot[slotId] = fps
                self?.lastFrameAtBySlot[slotId] = timestamp
                self?.decoderErrors.removeValue(forKey: slotId)
            }
        }
        receiver.onError = { [weak self] msg in
            Task { @MainActor in
                self?.decoderErrors[slotId] = msg
            }
        }
        receivers[slotId] = receiver
        receiver.start()
    }

    func stopReceiver(slotId: String) {
        receivers[slotId]?.stop()
        receivers.removeValue(forKey: slotId)
        runningSlotIds.remove(slotId)
        measuredFpsBySlot.removeValue(forKey: slotId)
    }

    func updateObsFrame(slotId: String, image: NSImage, at date: Date = Date()) {
        liveFrames[slotId] = image
        lastFrameAtBySlot[slotId] = date
    }

    func stopAll() {
        for receiver in receivers.values {
            receiver.stop()
        }
        receivers.removeAll()
        runningSlotIds.removeAll()
        measuredFpsBySlot.removeAll()
    }
}
