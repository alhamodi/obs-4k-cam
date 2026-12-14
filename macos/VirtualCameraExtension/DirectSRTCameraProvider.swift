import CoreMedia
import CoreMediaIO
import CoreVideo
import Foundation

final class DirectSRTStreamSource: NSObject, CMIOExtensionStreamSource {
    private(set) var stream: CMIOExtensionStream!
    let cameraIndex: Int
    private let _formats: [CMIOExtensionStreamFormat]
    private var timer: DispatchSourceTimer?
    private let timerQueue = DispatchQueue(label: "com.obscam.vcam.stream")

    init(cameraIndex: Int, localizedName: String, streamID: UUID) {
        self.cameraIndex = cameraIndex
        var fmtDesc: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            codecType: kCVPixelFormatType_32BGRA,
            width: 1280,
            height: 720,
            extensions: nil,
            formatDescriptionOut: &fmtDesc
        )
        if let desc = fmtDesc {
            self._formats = [
                CMIOExtensionStreamFormat(
                    formatDescription: desc,
                    maxFrameDuration: CMTime(value: 1, timescale: 30),
                    minFrameDuration: CMTime(value: 1, timescale: 60),
                    validFrameDurations: nil
                )
            ]
        } else {
            self._formats = []
        }
        super.init()
        self.stream = CMIOExtensionStream(
            localizedName: localizedName,
            streamID: streamID,
            direction: .source,
            clockType: .hostTime,
            source: self
        )
    }

    var formats: [CMIOExtensionStreamFormat] { _formats }

    var availableProperties: Set<CMIOExtensionProperty> {
        [.streamActiveFormatIndex, .streamFrameDuration]
    }

    func streamProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionStreamProperties {
        let props = CMIOExtensionStreamProperties(dictionary: [:])
        if properties.contains(.streamActiveFormatIndex) {
            props.activeFormatIndex = 0
        }
        if properties.contains(.streamFrameDuration) {
            props.frameDuration = CMTime(value: 1, timescale: 30)
        }
        return props
    }

    func setStreamProperties(_ streamProperties: CMIOExtensionStreamProperties) throws {}

    func authorizedToStartStream(for client: CMIOExtensionClient) -> Bool {
        true
    }

    func startStream() throws {
        stopStreamInternal()
        let src = DispatchSource.makeTimerSource(queue: timerQueue)
        src.schedule(deadline: .now(), repeating: .milliseconds(33))
        src.setEventHandler { [weak self] in
            self?.emitNextFrame()
        }
        timer = src
        src.resume()
    }

    func stopStream() throws {
        stopStreamInternal()
    }

    private func stopStreamInternal() {
        timer?.cancel()
        timer = nil
    }

    private func emitNextFrame() {
        let width: Int
        let height: Int
        let shared = DirectSRTFrameBridge.readFrame(cameraIndex: cameraIndex)
        if let shared {
            width = shared.width
            height = shared.height
        } else {
            width = 1280
            height = 720
        }

        var pixelBuffer: CVPixelBuffer?
        let attrs: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true
        ]
        guard CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            attrs as CFDictionary,
            &pixelBuffer
        ) == kCVReturnSuccess, let pb = pixelBuffer else { return }

        CVPixelBufferLockBaseAddress(pb, [])
        if let base = CVPixelBufferGetBaseAddress(pb) {
            let bytesPerRow = CVPixelBufferGetBytesPerRow(pb)
            if let shared {
                shared.bgraData.withUnsafeBytes { raw in
                    guard let srcBase = raw.baseAddress else { return }
                    let rowBytes = width * 4
                    for row in 0..<height {
                        memcpy(base.advanced(by: row * bytesPerRow), srcBase.advanced(by: row * rowBytes), min(bytesPerRow, rowBytes))
                    }
                }
            } else {
                // Dark studio standby frame until DirectSRT pushes real frames
                memset(base, 18, bytesPerRow * height)
            }
        }
        CVPixelBufferUnlockBaseAddress(pb, [])

        var fmt: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pb, formatDescriptionOut: &fmt)
        guard let desc = fmt else { return }

        let now = CMClockGetTime(CMClockGetHostTimeClock())
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: now,
            decodeTimeStamp: .invalid
        )
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pb,
            formatDescription: desc,
            sampleTiming: &timing,
            sampleBufferOut: &sample
        )
        if let sample {
            let hostNs = UInt64(max(0, CMTimeGetSeconds(now) * 1_000_000_000))
            stream.send(sample, discontinuity: [], hostTimeInNanoseconds: hostNs)
        }
    }
}

final class DirectSRTDeviceSource: NSObject, CMIOExtensionDeviceSource {
    private(set) var device: CMIOExtensionDevice!
    private let streamSource: DirectSRTStreamSource

    init(cameraIndex: Int, localizedName: String, deviceID: UUID, streamID: UUID) {
        self.streamSource = DirectSRTStreamSource(
            cameraIndex: cameraIndex,
            localizedName: "\(localizedName) Stream",
            streamID: streamID
        )
        super.init()
        self.device = CMIOExtensionDevice(
            localizedName: localizedName,
            deviceID: deviceID,
            legacyDeviceID: nil,
            source: self
        )
        try? self.device.addStream(streamSource.stream)
    }

    var availableProperties: Set<CMIOExtensionProperty> {
        [.deviceTransportType, .deviceModel]
    }

    func deviceProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionDeviceProperties {
        let props = CMIOExtensionDeviceProperties(dictionary: [:])
        if properties.contains(.deviceTransportType) {
            props.transportType = 0x76697274 // kIOAudioDeviceTransportTypeVirtual ('virt')
        }
        if properties.contains(.deviceModel) {
            props.model = "OBS 4K Cam DirectSRT Virtual Camera"
        }
        return props
    }

    func setDeviceProperties(_ deviceProperties: CMIOExtensionDeviceProperties) throws {}
}

final class DirectSRTCameraProviderSource: NSObject, CMIOExtensionProviderSource {
    private(set) var provider: CMIOExtensionProvider!
    private var devices: [DirectSRTDeviceSource] = []

    init(clientQueue: DispatchQueue?) {
        super.init()
        self.provider = CMIOExtensionProvider(source: self, clientQueue: clientQueue)
        for index in 1...4 {
            let devUUID = UUID(uuidString: String(format: "D14EC500-0000-4000-8000-0000000000%02d", index))!
            let strUUID = UUID(uuidString: String(format: "D14EC501-0000-4000-8000-0000000000%02d", index))!
            let dev = DirectSRTDeviceSource(
                cameraIndex: index,
                localizedName: "DirectSRT Camera \(index)",
                deviceID: devUUID,
                streamID: strUUID
            )
            devices.append(dev)
            try? provider.addDevice(dev.device)
        }
    }

    func connect(to client: CMIOExtensionClient) throws {}
    func disconnect(from client: CMIOExtensionClient) {}

    var availableProperties: Set<CMIOExtensionProperty> {
        [.providerManufacturer]
    }

    func providerProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionProviderProperties {
        let props = CMIOExtensionProviderProperties(dictionary: [:])
        if properties.contains(.providerManufacturer) {
            props.manufacturer = "OBS 4K Cam Studio"
        }
        return props
    }

    func setProviderProperties(_ providerProperties: CMIOExtensionProviderProperties) throws {}
}
