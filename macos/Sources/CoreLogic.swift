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
