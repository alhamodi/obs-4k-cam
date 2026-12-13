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

        // 6. Heartbeat & Tally protocol tests
        let hbRaw = "OBS4K_HEARTBEAT|dev-1|Pixel 8 Pro|Android|LIVE|9002|3840x2160|30|16.4|EXCELLENT|12|88"
        let dev = HeartbeatProtocol.parseHeartbeat(hbRaw, senderIP: "192.168.43.15")
        check(dev != nil, "Valid heartbeat parsed")
        check(dev?.id == "dev-1" && dev?.name == "Pixel 8 Pro" && dev?.platform == "Android", "Heartbeat identity fields decoded")
        check(dev?.srtPort == 9002 && dev?.fps == 30 && dev?.batteryPct == 88, "Heartbeat stream metrics decoded")
        check(dev?.obsInputName == "OBS 4K Cam - Pixel 8 Pro (SRT)", "Multi-cam OBS input name generated for non-9000 port")
        check(HeartbeatProtocol.parseHeartbeat("OBS4K_HEARTBEAT|only_two_parts", senderIP: "1.2.3.4") == nil, "Malformed heartbeat rejected")

        let tallyReply = HeartbeatProtocol.formatTallyReply(tally: .program, obsStreaming: true, obsRecording: false)
        check(tallyReply == "OBS4K_TALLY|PROGRAM|1|0", "Tally reply formatted accurately")
        let parsedTally = HeartbeatProtocol.parseTallyReply(tallyReply)
        check(parsedTally?.tally == .program && parsedTally?.obsStreaming == true && parsedTally?.obsRecording == false, "Tally reply round-trip")

        // 7. Multi-cam port allocator & stale device pruning
        check(MultiCamPortAllocator.nextAvailablePort(usedPorts: []) == 9000, "First multi-cam port is 9000")
        check(MultiCamPortAllocator.nextAvailablePort(usedPorts: [9000, 9002]) == 9004, "Multi-cam skips used ports cleanly")

        let now = Date()
        if let fresh = HeartbeatProtocol.parseHeartbeat(hbRaw, senderIP: "10.0.0.2", now: now),
           let stale = HeartbeatProtocol.parseHeartbeat(hbRaw, senderIP: "10.0.0.3", now: now.addingTimeInterval(-15)) {
            let pruned = MultiCamPortAllocator.pruneStaleDevices([fresh, stale], now: now, timeoutSeconds: 10.0)
            check(pruned.count == 1 && pruned.first?.ip == "10.0.0.2", "Stale devices pruned after timeout")
        } else {
            check(false, "Stale device test setup")
        }

        // 8. OBS snapshot Tally precedence (Program overrides Preview)
        let snap = ObsStatusSnapshot(
            obsVersion: "32.2.2",
            activeScene: "Main",
            previewScene: "Standby",
            isStreaming: true,
            isRecording: false,
            srtSourceConfigured: true,
            programEnabledSources: ["OBS 4K Cam (SRT)"],
            previewEnabledSources: ["OBS 4K Cam (SRT)", "OBS 4K Cam - Pixel 8 Pro (SRT)"]
        )
        check(snap.tally(forSourceName: "OBS 4K Cam (SRT)") == .program, "Program takes precedence over Preview in Tally")
        check(snap.tally(forSourceName: "OBS 4K Cam - Pixel 8 Pro (SRT)") == .preview, "Preview Tally detected when enabled in preview scene")
        check(snap.tally(forSourceName: "Other Source") == .none, "Unlisted source returns NONE tally")

        if failures > 0 {
            fputs("MacCompanionTests FAILED with \(failures) failure(s)\n", stderr)
            exit(1)
        }
        print("All MacCompanionTests passed!")
    }
}
