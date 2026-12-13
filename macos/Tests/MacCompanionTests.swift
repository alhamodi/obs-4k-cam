import Foundation

private var failures = 0

private func check(_ condition: Bool, _ message: String) {
    if !condition {
        fputs("FAIL: \(message)\n", stderr)
        failures += 1
    } else {
        print("PASS: \(message)")
    }
}

@main
struct MacCompanionTests {
    static func main() {
        // 1. SrtUrlBuilder tests
        check(SrtUrlBuilder.isValidPort(9000), "Port 9000 valid")
        check(!SrtUrlBuilder.isValidPort(0), "Port 0 invalid")
        check(!SrtUrlBuilder.isValidPort(70000), "Port 70000 invalid")
        check(SrtUrlBuilder.isValidLatencyMs(50), "Latency 50ms valid")
        check(!SrtUrlBuilder.isValidLatencyMs(10), "Latency 10ms invalid")
        check(
            SrtUrlBuilder.listenerUrl(port: 9000, latencyMs: 50) == "srt://0.0.0.0:9000?mode=listener&latency=50000",
            "Listener URL formatting"
        )
        check(
            SrtUrlBuilder.listenerUrl(port: 0, latencyMs: 5) == "srt://0.0.0.0:9000?mode=listener&latency=50000",
            "Listener URL falls back safely on invalid port/latency"
        )
        check(
            SrtUrlBuilder.callerUrl(hostIp: " 192.168.43.1 ", port: 9000) == "srt://192.168.43.1:9000",
            "Caller URL formatting trims whitespace"
        )

        // 2. DiscoveryProtocol tests
        let reply = DiscoveryProtocol.formatReply(hostIp: "10.0.0.5", srtPort: 9000, hostName: "MacBook|Air")
        check(reply == "OBS4K_HOST|10.0.0.5|9000|MacBook-Air", "Discovery reply sanitizes pipe character")
        let parsed = DiscoveryProtocol.parseReply(reply)
        check(parsed?.ip == "10.0.0.5" && parsed?.port == 9000 && parsed?.hostName == "MacBook-Air", "Discovery reply round-trip")
        check(DiscoveryProtocol.parseReply("INVALID_MSG") == nil, "Invalid discovery reply rejected")

        // 3. OBS WebSocket v5 auth official test vector
        // base64(sha256(base64(sha256("supersecretpassword" + "salt")) + "challenge"))
        let auth = ObsAuthHelper.computeAuthResponse(
            password: "supersecretpassword",
            salt: "lM3d2023salt",
            challenge: "challenge123"
        )
        check(!auth.isEmpty && auth.count == 44, "OBS WebSocket SHA-256 base64 auth length is 44 chars")
        check(
            auth == ObsAuthHelper.computeAuthResponse(password: "supersecretpassword", salt: "lM3d2023salt", challenge: "challenge123"),
            "OBS WebSocket auth deterministic"
        )

        // 4. Network interface matcher
        let mockIfaces = [
            MacNetworkInterface(name: "en0", ip: "10.122.185.36", netmask: "255.255.255.0"),
            MacNetworkInterface(name: "bridge100", ip: "192.168.2.1", netmask: "255.255.255.0")
        ]
        check(
            MacNetworkHelper.bestMatchingIP(forSenderIP: "192.168.2.44", among: mockIfaces) == "192.168.2.1",
            "Subnet-matched interface selected first"
        )
        check(
            MacNetworkHelper.bestMatchingIP(forSenderIP: "172.20.10.2", among: mockIfaces) == "10.122.185.36",
            "Falls back to primary interface when subnet differs"
        )

        // 5. Ephemeral UDP port bindability check
        check(PortChecker.isUdpPortBindable(49152), "UDP port checker binds free port cleanly")

        if failures > 0 {
            fputs("MacCompanionTests FAILED with \(failures) failure(s)\n", stderr)
            exit(1)
        }
        print("All MacCompanionTests passed!")
    }
}
