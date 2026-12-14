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

    private let queue = DispatchQueue(label: "com.obscam.mac.srt-preview")
    private let lock = NSLock()
    private var process: Process?
    private var stdoutPipe: Pipe?
    private var stderrPipe: Pipe?
    private var frameBuffer = Data()
    private var frameTimestamps: [Date] = []
    private var isStopped = false

    var onFrame: (@Sendable (Data, Double) -> Void)?
    var onError: (@Sendable (String) -> Void)?

    init(slotId: String, port: Int, latencyMs: Int = 50) {
        self.slotId = slotId
        self.port = port
        self.latencyMs = latencyMs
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
            onError?("ffmpeg not found for Direct SRT decoding")
            return
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: ffmpegPath)
        let srtInput = SrtUrlBuilder.listenerUrl(port: port, latencyMs: latencyMs)
        proc.arguments = [
            "-nostdin",
            "-hide_banner",
            "-loglevel", "error",
            "-hwaccel", "videotoolbox",
            "-fflags", "nobuffer",
            "-flags", "low_delay",
            "-analyzeduration", "2000000",
            "-probesize", "2000000",
            "-i", srtInput,
            "-vf", "scale=\(targetWidth):-2",
            "-r", "\(fps)",
            "-f", "image2pipe",
            "-vcodec", "mjpeg",
            "-q:v", "6",
            "-flush_packets", "1",
            "pipe:1"
        ]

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
        } catch {
            onError?("Failed to launch ffmpeg DirectSRT: \(error.localizedDescription)")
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
        lock.unlock()

        if let latest = extracted.last {
            onFrame?(latest, measuredFps)
        }
    }

    func stop() {
        lock.lock()
        isStopped = true
        let proc = process
        let out = stdoutPipe
        let err = stderrPipe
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
    }
}

@MainActor
final class SrtVideoPreviewManager: ObservableObject {
    @Published var liveFrames: [String: NSImage] = [:]
    @Published var measuredFpsBySlot: [String: Double] = [:]
    @Published var decoderErrors: [String: String] = [:]

    private var receivers: [String: SrtStreamPreviewReceiver] = [:]

    deinit {
        for receiver in receivers.values {
            receiver.stop()
        }
    }

    func startReceiver(slotId: String, port: Int, latencyMs: Int) {
        if let existing = receivers[slotId], existing.port == port && existing.latencyMs == latencyMs {
            return
        }
        receivers[slotId]?.stop()

        let receiver = SrtStreamPreviewReceiver(slotId: slotId, port: port, latencyMs: latencyMs)
        receiver.onFrame = { [weak self] data, fps in
            guard let img = NSImage(data: data) else { return }
            Task { @MainActor in
                self?.liveFrames[slotId] = img
                self?.measuredFpsBySlot[slotId] = fps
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
        measuredFpsBySlot.removeValue(forKey: slotId)
    }

    func updateObsFrame(slotId: String, image: NSImage) {
        liveFrames[slotId] = image
    }

    func stopAll() {
        for receiver in receivers.values {
            receiver.stop()
        }
        receivers.removeAll()
        measuredFpsBySlot.removeAll()
    }
}
