import Darwin
import Foundation

struct MacNetworkInterface: Identifiable, Hashable {
    var id: String { "\(name)-\(ip)" }
    let name: String
    let ip: String
    let netmask: String
}

enum MacNetworkHelper {
    static func activeIPv4Interfaces() -> [MacNetworkInterface] {
        var result: [MacNetworkInterface] = []
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else { return [] }
        defer { freeifaddrs(ifaddrPtr) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            defer { ptr = current.pointee.ifa_next }
            let flags = Int32(current.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0,
                  (flags & IFF_RUNNING) != 0,
                  (flags & IFF_LOOPBACK) == 0,
                  let addr = current.pointee.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_INET) else { continue }

            let name = String(cString: current.pointee.ifa_name)
            var ipBuf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            var sin = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
            inet_ntop(AF_INET, &sin.sin_addr, &ipBuf, socklen_t(INET_ADDRSTRLEN))
            let ip = String(cString: ipBuf)

            var mask = "255.255.255.0"
            if let netmaskPtr = current.pointee.ifa_netmask {
                var maskBuf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                var mSin = netmaskPtr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
                inet_ntop(AF_INET, &mSin.sin_addr, &maskBuf, socklen_t(INET_ADDRSTRLEN))
                mask = String(cString: maskBuf)
            }

            result.append(MacNetworkInterface(name: name, ip: ip, netmask: mask))
        }

        return result.sorted { lhs, rhs in
            priority(lhs.name) < priority(rhs.name)
        }
    }

    static func bestMatchingIP(forSenderIP senderIP: String, among interfaces: [MacNetworkInterface] = activeIPv4Interfaces()) -> String? {
        let senderParts = senderIP.split(separator: ".").prefix(3)
        if senderParts.count == 3 {
            let prefix = senderParts.joined(separator: ".") + "."
            if let exactSubnet = interfaces.first(where: { $0.ip.hasPrefix(prefix) }) {
                return exactSubnet.ip
            }
        }
        return interfaces.first?.ip
    }

    private static func priority(_ name: String) -> Int {
        let lower = name.lowercased()
        if lower == "en0" { return 0 }
        if lower.hasPrefix("en") { return 1 }
        if lower.hasPrefix("bridge") { return 2 }
        return 3
    }
}

final class UdpDiscoveryResponder: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.obscam.mac.udp-discovery")
    private let portLock = NSLock()
    private var _srtPort: Int = 9000
    private var fd: Int32 = -1
    private var readSource: DispatchSourceRead?

    var srtPort: Int {
        get {
            portLock.lock()
            defer { portLock.unlock() }
            return _srtPort
        }
        set {
            portLock.lock()
            _srtPort = newValue
            portLock.unlock()
        }
    }

    var onClientPing: (@Sendable (String) -> Void)?
    var onBindStatus: (@Sendable (Bool, String?) -> Void)?
    var onDeviceHeartbeat: (@Sendable (ConnectedDevice) -> Void)?

    private var _tallyProvider: (@Sendable (ConnectedDevice) -> (TallyState, Bool, Bool))?
    var tallyProvider: (@Sendable (ConnectedDevice) -> (TallyState, Bool, Bool))? {
        get {
            portLock.lock()
            defer { portLock.unlock() }
            return _tallyProvider
        }
        set {
            portLock.lock()
            _tallyProvider = newValue
            portLock.unlock()
        }
    }

    private var _commandProvider: (@Sendable (ConnectedDevice) -> RemoteOperatorCommand?)?
    var commandProvider: (@Sendable (ConnectedDevice) -> RemoteOperatorCommand?)? {
        get {
            portLock.lock()
            defer { portLock.unlock() }
            return _commandProvider
        }
        set {
            portLock.lock()
            _commandProvider = newValue
            portLock.unlock()
        }
    }

    func start() {
        queue.async { [weak self] in
            self?.startOnQueue()
        }
    }

    func stop() {
        queue.async { [weak self] in
            self?.readSource?.cancel()
            self?.readSource = nil
            if let fd = self?.fd, fd >= 0 {
                close(fd)
            }
            self?.fd = -1
        }
    }

    private func startOnQueue() {
        guard fd < 0 else { return }
        let sock = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard sock >= 0 else {
            onBindStatus?(false, "Socket creation failed")
            return
        }

        var yes: Int32 = 1
        setsockopt(sock, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(sock, SOL_SOCKET, SO_REUSEPORT, &yes, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(sock, SOL_SOCKET, SO_BROADCAST, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = UInt16(9001).bigEndian
        addr.sin_addr.s_addr = INADDR_ANY.bigEndian

        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                bind(sock, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else {
            let err = String(cString: strerror(errno))
            close(sock)
            onBindStatus?(false, err)
            return
        }

        fd = sock
        let source = DispatchSource.makeReadSource(fileDescriptor: sock, queue: queue)
        source.setEventHandler { [weak self] in
            self?.handleIncomingPacket()
        }
        source.setCancelHandler { [weak self] in
            if let currentFd = self?.fd, currentFd >= 0 {
                close(currentFd)
                self?.fd = -1
            }
        }
        readSource = source
        source.resume()
        onBindStatus?(true, nil)
    }

    private func handleIncomingPacket() {
        guard fd >= 0 else { return }
        var buffer = [UInt8](repeating: 0, count: 1024)
        var sender = sockaddr_in()
        var senderLen = socklen_t(MemoryLayout<sockaddr_in>.size)

        let count = withUnsafeMutablePointer(to: &sender) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                recvfrom(fd, &buffer, buffer.count, 0, sa, &senderLen)
            }
        }
        guard count > 0 else { return }

        let message = String(bytes: buffer.prefix(count), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        var senderIpBuf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        inet_ntop(AF_INET, &sender.sin_addr, &senderIpBuf, socklen_t(INET_ADDRSTRLEN))
        let senderIP = String(cString: senderIpBuf)

        if message == DiscoveryProtocol.discoverMessage {
            let hostIP = MacNetworkHelper.bestMatchingIP(forSenderIP: senderIP) ?? ""
            let hostName = Host.current().localizedName ?? ProcessInfo.processInfo.hostName
            let response = DiscoveryProtocol.formatReply(hostIp: hostIP, srtPort: srtPort, hostName: hostName)
            sendReply(response, to: &sender, len: senderLen)
            onClientPing?(senderIP)
        } else if message.hasPrefix(HeartbeatProtocol.heartbeatPrefix),
                  var device = HeartbeatProtocol.parseHeartbeat(message, senderIP: senderIP) {
            let (tally, streaming, recording) = tallyProvider?(device) ?? (.none, false, false)
            let pendingCmd = commandProvider?(device)
            device.tally = tally
            let reply = HeartbeatProtocol.formatTallyReply(
                tally: tally,
                obsStreaming: streaming,
                obsRecording: recording,
                commandId: pendingCmd?.id,
                commandPayload: pendingCmd?.payload
            )
            sendReply(reply, to: &sender, len: senderLen)
            onDeviceHeartbeat?(device)
        }
    }

    private func sendReply(_ text: String, to sender: inout sockaddr_in, len: socklen_t) {
        let bytes = Array(text.utf8)
        _ = bytes.withUnsafeBytes { raw in
            withUnsafePointer(to: &sender) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    sendto(fd, raw.baseAddress, raw.count, 0, sa, len)
                }
            }
        }
    }
}
