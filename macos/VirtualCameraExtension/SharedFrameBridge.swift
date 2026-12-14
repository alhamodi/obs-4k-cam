import AppKit
import Darwin
import Foundation

/// POSIX Shared-Memory BGRA frame transport between macOS Studio Ingest Engine
/// and CoreMediaIO Camera Extension (`DirectSRT Camera 1..4`).
enum DirectSRTFrameBridge {
    static let maxWidth = 1280
    static let maxHeight = 720
    static let headerSize = 32 // 4 x UInt64: magic, sequence, width|height, timestampNs
    static let maxPayloadBytes = maxWidth * maxHeight * 4
    static let totalShmBytes = headerSize + maxPayloadBytes
    private static let magic: UInt64 = 0x4F425334_4B564341 // "OBS4KVCA"

    static func bridgeFileUrl(forCameraIndex index: Int) -> URL {
        let safe = min(4, max(1, index))
        if let groupUrl = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.obscam.srt4k.mac") {
            let ok = (try? FileManager.default.createDirectory(at: groupUrl, withIntermediateDirectories: true)) != nil
            if ok && FileManager.default.isWritableFile(atPath: groupUrl.path) {
                return groupUrl.appendingPathComponent("obs4k_vcam_\(safe).mmap")
            }
        }
        return FileManager.default.temporaryDirectory.appendingPathComponent("obs4k_vcam_\(safe).mmap")
    }

    static func writeFrame(
        cameraIndex: Int,
        bgraData: Data,
        width: Int,
        height: Int,
        timestampNs: UInt64 = UInt64(Date().timeIntervalSince1970 * 1_000_000_000)
    ) -> Bool {
        guard width > 0, height > 0, width <= maxWidth, height <= maxHeight else { return false }
        let expected = width * height * 4
        guard bgraData.count >= expected else { return false }

        let path = bridgeFileUrl(forCameraIndex: cameraIndex).path
        let fd = open(path, O_CREAT | O_RDWR, 0o666)
        guard fd >= 0 else { return false }
        defer { close(fd) }

        if ftruncate(fd, off_t(totalShmBytes)) != 0 { return false }
        guard let ptr = mmap(nil, totalShmBytes, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0),
              ptr != MAP_FAILED else {
            return false
        }
        defer { munmap(ptr, totalShmBytes) }

        let hdr = ptr.assumingMemoryBound(to: UInt64.self)
        let prevSeq = hdr[0] == magic ? hdr[1] : 0
        hdr[0] = magic
        hdr[2] = (UInt64(width) << 32) | UInt64(height)
        hdr[3] = timestampNs

        let dst = ptr.advanced(by: headerSize)
        bgraData.withUnsafeBytes { raw in
            if let base = raw.baseAddress {
                memcpy(dst, base, expected)
            }
        }
        OSMemoryBarrier()
        hdr[1] = prevSeq &+ 1
        return true
    }

    static func writeImage(cameraIndex: Int, imageData: Data) -> Bool {
        guard let rep = NSBitmapImageRep(data: imageData) else { return false }
        let targetW = min(maxWidth, rep.pixelsWide)
        let targetH = min(maxHeight, rep.pixelsHigh)
        guard targetW > 0, targetH > 0 else { return false }

        var bgra = Data(count: targetW * targetH * 4)
        let ok = bgra.withUnsafeMutableBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return false }
            let cs = CGColorSpaceCreateDeviceRGB()
            let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            guard let ctx = CGContext(
                data: base,
                width: targetW,
                height: targetH,
                bitsPerComponent: 8,
                bytesPerRow: targetW * 4,
                space: cs,
                bitmapInfo: bitmapInfo
            ), let cg = rep.cgImage else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
            return true
        }
        guard ok else { return false }
        return writeFrame(cameraIndex: cameraIndex, bgraData: bgra, width: targetW, height: targetH)
    }

    static func readFrame(cameraIndex: Int) -> (sequence: UInt64, width: Int, height: Int, timestampNs: UInt64, bgraData: Data)? {
        let path = bridgeFileUrl(forCameraIndex: cameraIndex).path
        let fd = open(path, O_RDONLY)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        guard let ptr = mmap(nil, totalShmBytes, PROT_READ, MAP_SHARED, fd, 0),
              ptr != MAP_FAILED else {
            return nil
        }
        defer { munmap(ptr, totalShmBytes) }

        let hdr = ptr.assumingMemoryBound(to: UInt64.self)
        guard hdr[0] == magic else { return nil }
        let seq = hdr[1]
        OSMemoryBarrier()
        let packedDims = hdr[2]
        let ts = hdr[3]
        let w = Int(packedDims >> 32)
        let h = Int(packedDims & 0xFFFF_FFFF)
        guard w > 0, h > 0, w <= maxWidth, h <= maxHeight else { return nil }
        let payload = Data(bytes: ptr.advanced(by: headerSize), count: w * h * 4)
        return (seq, w, h, ts, payload)
    }

    static func clear(cameraIndex: Int) {
        try? FileManager.default.removeItem(at: bridgeFileUrl(forCameraIndex: cameraIndex))
    }
}
