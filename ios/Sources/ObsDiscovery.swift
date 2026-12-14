import Darwin
import Foundation

struct CompanionTallyReply: Sendable {
    let tally: String
    let obsStreaming: Bool
    let obsRecording: Bool
    let commandId: Int?
    let commandPayload: String?
}

struct DiscoveryResult: Sendable {
    let ip: String?
    let port: Int?
    let hostName: String?
    let viaCompanion: Bool
    let localIps: [String]
}

struct ConnectionDiagnosticsReport: Sendable {
    let hasLocalNetwork: Bool
    let localIp: String?
    let companionUdpResponsive: Bool
    let obsWsReachable: Bool
    let rttMs: Int?
    let udpSendOk: Bool

    var passed: Bool {
        hasLocalNetwork && (companionUdpResponsive || obsWsReachable || udpSendOk)
    }
}

enum ObsDiscovery {
    private static let discoveryUdpPort: UInt16 = 9001
    private static let obsWsPort: UInt16 = 4455

    private struct NetInterface {
        let ip: String
        let broadcastIp: String?
        let priority: Int
    }

    static func currentLocalIPs() -> [String] {
        collectLocalInterfaces().map(\.ip)
    }

    static func findObsHost() async -> DiscoveryResult {
        await Task.detached(priority: .userInitiated) {
            let nets = collectLocalInterfaces()
            let localIps = nets.map(\.ip)

            if let udpHit = probeCompanionUdp(nets: nets) {
                return DiscoveryResult(
                    ip: udpHit.ip,
                    port: udpHit.port,
                    hostName: udpHit.hostName,
                    viaCompanion: true,
                    localIps: localIps
                )
            }

            let foundIp = await probeObsWebSocketSubnet(nets: nets)
            return DiscoveryResult(
                ip: foundIp,
                port: nil,
                hostName: nil,
                viaCompanion: false,
                localIps: localIps
            )
        }.value
    }

    static func sendCompanionHeartbeat(
        hostIp: String,
        deviceId: String,
        deviceName: String,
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
        codec: String = "HEVC"
    ) async -> CompanionTallyReply? {
        let trimmed = hostIp.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, (1...65535).contains(srtPort) else { return nil }
        return await Task.detached(priority: .utility) {
            let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
            guard fd >= 0 else { return nil }
            defer { close(fd) }

            var tv = timeval(tv_sec: 0, tv_usec: 350_000)
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

            var dst = sockaddr_in()
            dst.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            dst.sin_family = sa_family_t(AF_INET)
            dst.sin_port = discoveryUdpPort.bigEndian
            guard inet_pton(AF_INET, trimmed, &dst.sin_addr) == 1 else { return nil }

            let cleanId = deviceId.replacingOccurrences(of: "|", with: "-")
            let cleanName = deviceName.replacingOccurrences(of: "|", with: "-")
            let cleanCodec = codec.replacingOccurrences(of: "|", with: "-")
            let packet = String(
                format: "OBS4K_HEARTBEAT|%@|%@|iOS|%@|%d|%@|%d|%.2f|%@|%d|%d|%.1f|%d|%d|%@",
                cleanId.isEmpty ? "ios-cam" : cleanId,
                cleanName.isEmpty ? "iPhone" : cleanName,
                state,
                srtPort,
                resolution,
                fps,
                max(0.0, mbps),
                quality,
                rttMs,
                min(100, max(0, batteryPct)),
                max(0.0, tempC),
                audioDb,
                audioMuted ? 1 : 0,
                cleanCodec.isEmpty ? "HEVC" : cleanCodec
            )
            let bytes = Array(packet.utf8)
            _ = bytes.withUnsafeBytes { raw in
                withUnsafePointer(to: &dst) { ptr in
                    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                        sendto(fd, raw.baseAddress, raw.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }

            var buf = [UInt8](repeating: 0, count: 512)
            var sender = sockaddr_in()
            var senderLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = withUnsafeMutablePointer(to: &sender) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    recvfrom(fd, &buf, buf.count, 0, sa, &senderLen)
                }
            }
            guard n > 0, let reply = String(bytes: buf.prefix(n), encoding: .utf8) else { return nil }
            let parts = reply.trimmingCharacters(in: .whitespacesAndNewlines)
                .split(separator: "|", omittingEmptySubsequences: false)
                .map(String.init)
            guard parts.count >= 4, parts[0] == "OBS4K_TALLY" else { return nil }
            let cmdId = parts.count >= 6 ? Int(parts[4]) : nil
            let cmdPayload = (parts.count >= 6 && !parts[5].isEmpty) ? parts[5] : nil
            return CompanionTallyReply(
                tally: parts[1],
                obsStreaming: parts[2] == "1",
                obsRecording: parts[3] == "1",
                commandId: cmdId,
                commandPayload: cmdPayload
            )
        }.value
    }

    static func runDiagnostics(hostIp: String, port: Int) async -> ConnectionDiagnosticsReport {
        await Task.detached(priority: .userInitiated) {
            let nets = collectLocalInterfaces()
            let localIp = nets.first?.ip
            guard !nets.isEmpty else {
                return ConnectionDiagnosticsReport(
                    hasLocalNetwork: false,
                    localIp: nil,
                    companionUdpResponsive: false,
                    obsWsReachable: false,
                    rttMs: nil,
                    udpSendOk: false
                )
            }

            let trimmedIp = hostIp.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedIp.isEmpty, (1...65535).contains(port) else {
                return ConnectionDiagnosticsReport(
                    hasLocalNetwork: true,
                    localIp: localIp,
                    companionUdpResponsive: false,
                    obsWsReachable: false,
                    rttMs: nil,
                    udpSendOk: false
                )
            }

            let start = Date()
            let wsOpen = isTcpPortOpen(ip: trimmedIp, port: obsWsPort, timeoutMs: 1200)
            let rtt = wsOpen ? Int(Date().timeIntervalSince(start) * 1000) : nil
            let companionOk = probeCompanionDirect(ip: trimmedIp)
            let udpOk = canSendUdp(ip: trimmedIp, port: UInt16(port))

            return ConnectionDiagnosticsReport(
                hasLocalNetwork: true,
                localIp: localIp,
                companionUdpResponsive: companionOk,
                obsWsReachable: wsOpen,
                rttMs: rtt,
                udpSendOk: udpOk
            )
        }.value
    }

    private static func collectLocalInterfaces() -> [NetInterface] {
        var result: [NetInterface] = []
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let firstAddr = ifaddrPtr else { return [] }
        defer { freeifaddrs(ifaddrPtr) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = ptr {
            defer { ptr = current.pointee.ifa_next }
            let flags = Int32(current.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0 else { continue }
            guard let addr = current.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }

            let name = String(cString: current.pointee.ifa_name).lowercased()
            let priority: Int
            if name.hasPrefix("bridge") || name.hasPrefix("ap") {
                priority = 0
            } else if name.hasPrefix("en") {
                priority = 1
            } else {
                priority = 2
            }

            var ipBuffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            var sin = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
            inet_ntop(AF_INET, &sin.sin_addr, &ipBuffer, socklen_t(INET_ADDRSTRLEN))
            let ip = String(cString: ipBuffer)

            var broadcastIp: String?
            if (flags & IFF_BROADCAST) != 0, let dst = current.pointee.ifa_dstaddr, dst.pointee.sa_family == UInt8(AF_INET) {
                var bBuf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                var bSin = dst.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
                inet_ntop(AF_INET, &bSin.sin_addr, &bBuf, socklen_t(INET_ADDRSTRLEN))
                broadcastIp = String(cString: bBuf)
            }

            result.append(NetInterface(ip: ip, broadcastIp: broadcastIp, priority: priority))
        }
        return result.sorted { $0.priority < $1.priority }
    }

    private static func probeCompanionDirect(ip: String) -> Bool {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return false }
        defer { close(fd) }

        var tv = timeval(tv_sec: 0, tv_usec: 600_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var dst = sockaddr_in()
        dst.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        dst.sin_family = sa_family_t(AF_INET)
        dst.sin_port = discoveryUdpPort.bigEndian
        guard inet_pton(AF_INET, ip, &dst.sin_addr) == 1 else { return false }

        let payload = Array("OBS4K_DISCOVER".utf8)
        _ = payload.withUnsafeBytes { bytes in
            withUnsafePointer(to: &dst) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    sendto(fd, bytes.baseAddress, bytes.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }

        var buffer = [UInt8](repeating: 0, count: 256)
        var sender = sockaddr_in()
        var senderLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        let received = withUnsafeMutablePointer(to: &sender) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                recvfrom(fd, &buffer, buffer.count, 0, sa, &senderLen)
            }
        }
        guard received > 0, let msg = String(bytes: buffer.prefix(received), encoding: .utf8) else {
            return false
        }
        return msg.hasPrefix("OBS4K_HOST|")
    }

    private static func canSendUdp(ip: String, port: UInt16) -> Bool {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return false }
        defer { close(fd) }

        var dst = sockaddr_in()
        dst.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        dst.sin_family = sa_family_t(AF_INET)
        dst.sin_port = port.bigEndian
        guard inet_pton(AF_INET, ip, &dst.sin_addr) == 1 else { return false }

        var zero: UInt8 = 0
        let sent = withUnsafePointer(to: &dst) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                sendto(fd, &zero, 1, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return sent >= 0
    }

    private static func probeCompanionUdp(nets: [NetInterface]) -> (ip: String, port: Int, hostName: String)? {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        var broadcastOn: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &broadcastOn, socklen_t(MemoryLayout<Int32>.size))

        var tv = timeval(tv_sec: 0, tv_usec: 700_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var targets = Set(nets.compactMap(\.broadcastIp))
        targets.insert("255.255.255.255")

        let payload = Array("OBS4K_DISCOVER".utf8)
        for target in targets {
            var dst = sockaddr_in()
            dst.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            dst.sin_family = sa_family_t(AF_INET)
            dst.sin_port = discoveryUdpPort.bigEndian
            if inet_pton(AF_INET, target, &dst.sin_addr) == 1 {
                _ = payload.withUnsafeBytes { bytes in
                    withUnsafePointer(to: &dst) { ptr in
                        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                            sendto(fd, bytes.baseAddress, bytes.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                        }
                    }
                }
            }
        }

        var buffer = [UInt8](repeating: 0, count: 512)
        var sender = sockaddr_in()
        var senderLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        let received = withUnsafeMutablePointer(to: &sender) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                recvfrom(fd, &buffer, buffer.count, 0, sa, &senderLen)
            }
        }

        guard received > 0, let msg = String(bytes: buffer.prefix(received), encoding: .utf8) else {
            return nil
        }

        let trimmed = msg.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("OBS4K_HOST|") else { return nil }
        let parts = trimmed.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        var ipBuf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        inet_ntop(AF_INET, &sender.sin_addr, &ipBuf, socklen_t(INET_ADDRSTRLEN))
        let senderIp = String(cString: ipBuf)

        let ip = parts.count > 1 && !parts[1].isEmpty ? parts[1] : senderIp
        let port = parts.count > 2 ? (Int(parts[2]) ?? 9000) : 9000
        let hostName = parts.count > 3 && !parts[3].isEmpty ? parts[3] : "Mac OBS"
        return (ip, port, hostName)
    }

    private static func probeObsWebSocketSubnet(nets: [NetInterface]) async -> String? {
        let localSet = Set(nets.map(\.ip))
        var candidates: [String] = []
        for net in nets {
            let parts = net.ip.split(separator: ".")
            guard parts.count == 4 else { continue }
            let prefix = "\(parts[0]).\(parts[1]).\(parts[2])"
            for host in 1...254 {
                let candidate = "\(prefix).\(host)"
                if !localSet.contains(candidate) {
                    candidates.append(candidate)
                }
            }
        }

        return await withTaskGroup(of: String?.self) { group in
            var index = 0
            let maxConcurrent = 48
            while index < min(maxConcurrent, candidates.count) {
                let ip = candidates[index]
                index += 1
                group.addTask { isTcpPortOpen(ip: ip, port: obsWsPort, timeoutMs: 350) ? ip : nil }
            }

            while let hit = await group.next() {
                if let ip = hit {
                    group.cancelAll()
                    return ip
                }
                if index < candidates.count {
                    let ip = candidates[index]
                    index += 1
                    group.addTask { isTcpPortOpen(ip: ip, port: obsWsPort, timeoutMs: 350) ? ip : nil }
                }
            }
            return nil
        }
    }

    private static func isTcpPortOpen(ip: String, port: UInt16, timeoutMs: Int32) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }

        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        guard inet_pton(AF_INET, ip, &addr.sin_addr) == 1 else { return false }

        let res = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                connect(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }

        if res == 0 { return true }
        guard errno == EINPROGRESS else { return false }

        var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        let polled = poll(&pfd, 1, timeoutMs)
        guard polled > 0 else { return false }

        var soError: Int32 = 0
        var len = socklen_t(MemoryLayout<Int32>.size)
        getsockopt(fd, SOL_SOCKET, SO_ERROR, &soError, &len)
        return soError == 0
    }
}
