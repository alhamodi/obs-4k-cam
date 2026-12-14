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

        // 9. v3 Extended Heartbeat (16 fields) + Operator Remote Commands
        let hbV3 = "OBS4K_HEARTBEAT|iphone15|iPhone 15|iOS|LIVE|9004|3840x2160|60|18.5|EXCELLENT|10|92|39.4|-18|0|HEVC"
        let devV3 = HeartbeatProtocol.parseHeartbeat(hbV3, senderIP: "192.168.43.20")
        check(devV3 != nil, "v3 extended 16-field heartbeat parsed")
        check(devV3?.tempC == 39.4 && devV3?.audioDb == -18 && devV3?.audioMuted == false && devV3?.codec == "HEVC", "v3 extended telemetry fields decoded accurately")

        let cmdPayload = RemoteCommandBuilder.setVideo(resolution: "4K", fps: 30, bitrateMbps: 16, codec: "HEVC")
        let cmdTally = HeartbeatProtocol.formatTallyReply(tally: .preview, obsStreaming: true, obsRecording: false, commandId: 42, commandPayload: cmdPayload)
        let parsedCmdTally = HeartbeatProtocol.parseTallyReply(cmdTally)
        check(parsedCmdTally?.tally == .preview && parsedCmdTally?.commandId == 42 && parsedCmdTally?.commandPayload == cmdPayload, "v3 Tally + Remote Command round-trip")

        let q = RemoteCommandQueue()
        let queued = q.enqueue(deviceId: "iphone15", payload: RemoteCommandBuilder.rename("Main A"), now: now)
        check(q.activeCommand(forDeviceId: "iphone15", now: now)?.id == queued.id, "RemoteCommandQueue returns active command within TTL")
        check(q.activeCommand(forDeviceId: "iphone15", now: now.addingTimeInterval(20), ttlSeconds: 8.0) == nil, "RemoteCommandQueue expires stale commands cleanly")

        // 10. Multi-Camera Registry (4–8 slots) & Conflict Detection
        var slots = CameraRegistryEngine.defaultSlots(count: 4)
        check(slots.count == 4 && slots[3].srtPort == 9006, "Default 4 camera slots initialized on ports 9000..9006")
        slots = CameraRegistryEngine.addSlot(to: slots)
        slots = CameraRegistryEngine.addSlot(to: slots)
        slots = CameraRegistryEngine.addSlot(to: slots)
        slots = CameraRegistryEngine.addSlot(to: slots)
        check(slots.count == 8 && slots[7].srtPort == 9014, "Camera slots expand up to 8")
        check(CameraRegistryEngine.addSlot(to: slots).count == 8, "Camera slots cap cleanly at 8")

        if let devV3 {
            let assignedIdx = CameraRegistryEngine.ingestHeartbeat(devV3, into: &slots, now: now)
            check(assignedIdx == 2 && slots[2].assignedDeviceId == "iphone15", "Device with port 9004 auto-binds to CAM 3 slot")
            _ = CameraRegistryEngine.expireStaleDevices(in: &slots, now: now.addingTimeInterval(20), timeoutSeconds: 10.0)
            check(slots[2].device == nil && slots[2].assignedDeviceId == "iphone15", "Stale expiration clears live state while preserving slot identity")
        }

        var conflictSlots = CameraRegistryEngine.defaultSlots(count: 4)
        conflictSlots[1].srtPort = 9000 // duplicate port with CAM 1
        conflictSlots[2].srtPort = 80   // invalid privileged port
        conflictSlots[0].assignedDeviceId = "same-phone"
        conflictSlots[3].assignedDeviceId = "same-phone" // duplicate device binding
        let conflicts = CameraRegistryValidator.detectConflicts(slots: conflictSlots)
        check(conflicts.count == 3, "Conflict validator detects duplicate port, invalid port, and duplicate device")

        // 11. Audio Dropout Detection
        var audio = AudioChannelState(volumeDb: 0.0, isMuted: false, syncOffsetMs: 0, liveLevelDb: -60, lastAudibleAt: now.addingTimeInterval(-10))
        check(audio.computeDropout(isLive: true, remoteMuted: false, now: now), "Audio dropout flagged after sustained silence while live & unmuted")
        check(!audio.computeDropout(isLive: true, remoteMuted: true, now: now), "Audio dropout suppressed when remotely muted")
        audio.liveLevelDb = -14
        check(!audio.computeDropout(isLive: true, remoteMuted: false, now: now), "Audible audio resets dropout flag")

        // 12. MJPEG Frame Scanner across split byte chunks
        let fakeJpeg1 = Data([0xFF, 0xD8, 0x11, 0x22, 0xFF, 0xD9])
        let fakeJpeg2 = Data([0xFF, 0xD8, 0x33, 0x44, 0x55, 0xFF, 0xD9])
        var streamBuf = Data([0x00, 0xAA]) + fakeJpeg1 + fakeJpeg2.prefix(3)
        let batch1 = JpegFrameScanner.extractJpegFrames(from: &streamBuf)
        check(batch1.count == 1 && batch1[0] == fakeJpeg1, "MJPEG scanner strips leading garbage and extracts full JPEG 1")
        streamBuf.append(fakeJpeg2.suffix(from: 3))
        let batch2 = JpegFrameScanner.extractJpegFrames(from: &streamBuf)
        check(batch2.count == 1 && batch2[0] == fakeJpeg2 && streamBuf.isEmpty, "MJPEG scanner extracts split JPEG 2 cleanly")

        // 13. v3.1 Relay Port Math + Strict 9-State Lifecycle Gating
        check(SrtUrlBuilder.relayPort(forSrtPort: 9000) == 10000, "Relay port 9000 -> 10000")
        check(SrtUrlBuilder.relayPort(forSrtPort: 9006) == 10006, "Relay port 9006 -> 10006")
        check(SrtUrlBuilder.udpRelayObsUrl(relayPort: 10000).contains("udp://127.0.0.1:10000"), "UDP relay OBS URL formatted")

        let stateDiscovered = CameraLifecycleEngine.evaluateState(
            hasRecentHeartbeat: true, isReceiverRunning: false, lastBytesAt: nil, lastFrameAt: nil,
            hasError: false, routingMode: .studioRelay, obsVerification: nil, now: now
        )
        check(stateDiscovered == .discovered, "Heartbeat alone is DISCOVERED (never LIVE/CONNECTED)")

        let stateDecoding = CameraLifecycleEngine.evaluateState(
            hasRecentHeartbeat: true, isReceiverRunning: true, lastBytesAt: now, lastFrameAt: nil,
            hasError: false, routingMode: .studioRelay, obsVerification: nil, now: now
        )
        check(stateDecoding == .decoding, "Incoming bytes without decoded frame yet is DECODING")

        let stateLive = CameraLifecycleEngine.evaluateState(
            hasRecentHeartbeat: true, isReceiverRunning: true, lastBytesAt: now, lastFrameAt: now,
            hasError: false, routingMode: .studioRelay, obsVerification: nil, now: now
        )
        check(stateLive == .live, "Recent decoded frame (<3s) promotes state to LIVE")

        let stateTimeout = CameraLifecycleEngine.evaluateState(
            hasRecentHeartbeat: true, isReceiverRunning: true, lastBytesAt: now.addingTimeInterval(-6),
            lastFrameAt: now.addingTimeInterval(-6), hasError: false, routingMode: .studioRelay, obsVerification: nil, now: now
        )
        check(stateTimeout == .reconnecting, "Frame stall (>3s) drops LIVE to RECONNECTING")

        let stateError = CameraLifecycleEngine.evaluateState(
            hasRecentHeartbeat: true, isReceiverRunning: true, lastBytesAt: now, lastFrameAt: now,
            hasError: true, routingMode: .studioRelay, obsVerification: nil, now: now
        )
        check(stateError == .error, "Decoder error transitions immediately to ERROR")

        // 14. Shared-Memory Frame Bridge Write/Read Round-Trip + Clear
        let testBgra = Data(repeating: 0xAA, count: 64 * 36 * 4)
        let wrote = DirectSRTFrameBridge.writeFrame(cameraIndex: 1, bgraData: testBgra, width: 64, height: 36, timestampNs: 123456)
        let readBack = DirectSRTFrameBridge.readFrame(cameraIndex: 1)
        check(wrote && readBack?.width == 64 && readBack?.height == 36 && readBack?.bgraData == testBgra, "Virtual Camera POSIX mmap bridge writes and reads BGRA frames")
        DirectSRTFrameBridge.clear(cameraIndex: 1)
        check(DirectSRTFrameBridge.readFrame(cameraIndex: 1) == nil, "Virtual Camera bridge clears shared file on stop")

        // 15. SystemPerformanceMonitor & DiagnosticsExporter
        let perf = SystemPerformanceMonitor.capture()
        check(perf.totalRamGb > 0 && perf.appMemoryMb >= 0, "Real host memory and process RSS captured")
        let exported = DiagnosticsExporter.formatReport(
            slots: slots, conflicts: [], obsConnected: false, obsVersion: "-",
            virtualCamStatus: "Blocked", udpActive: true, firewallSummary: "Enabled",
            perf: perf, events: []
        )
        check(exported.contains("OBS 4K Cam v3.1.0") && exported.contains("CAM 1"), "DiagnosticsExporter formats markdown diagnostic snapshot")

        // 16. v3.2 Universal QR Parser & Strict WebRTC LIVE Gating
        let parsedDeep = QrPairingUrlParser.parse("obs4kcam://pair?host=192.168.43.1&port=9002&name=iPhoneCam&token=tok123")
        check(parsedDeep?.host == "192.168.43.1" && parsedDeep?.port == 9002 && parsedDeep?.cameraName == "iPhoneCam" && parsedDeep?.token == "tok123", "Parses obs4kcam:// pairing URI cleanly")

        let parsedHttps = QrPairingUrlParser.parse("https://abc-xyz.trycloudflare.com/pair/TOKEN_999")
        check(parsedHttps?.token == "TOKEN_999" && parsedHttps?.signalBaseUrl == "https://abc-xyz.trycloudflare.com", "Parses HTTPS QR pairing link cleanly")

        let parsedGhPages = QrPairingUrlParser.parse("https://alhamodi.github.io/obs-4k-cam/pair/?token=TOK_GH&signal=https://t.trycloudflare.com")
        check(parsedGhPages?.token == "TOK_GH" && parsedGhPages?.signalBaseUrl == "https://t.trycloudflare.com", "Parses GitHub Pages pairing query cleanly")

        let rtcConnecting = CameraLifecycleEngine.evaluateState(
            hasRecentHeartbeat: false, isReceiverRunning: false, lastBytesAt: nil, lastFrameAt: nil,
            hasError: false, routingMode: .studioRelay, obsVerification: nil,
            transportType: .webrtc, webrtcFramesDecoded: 0, webrtcLastFrameAt: nil,
            webrtcPhoneConnected: false, hasActivePairingSession: true, now: now
        )
        check(rtcConnecting == .connecting, "WebRTC with QR waiting stays CONNECTING (never LIVE)")

        let rtcLive = CameraLifecycleEngine.evaluateState(
            hasRecentHeartbeat: false, isReceiverRunning: false, lastBytesAt: nil, lastFrameAt: nil,
            hasError: false, routingMode: .studioRelay, obsVerification: nil,
            transportType: .webrtc, webrtcFramesDecoded: 45, webrtcLastFrameAt: now,
            webrtcPhoneConnected: true, hasActivePairingSession: true, now: now
        )
        check(rtcLive == .live, "WebRTC transitions to LIVE only when real decoded frames arrive")

        let rtcSlot = CameraSlot(
            id: "cam-2", slotNumber: 2, customName: "PhoneWeb", srtPort: 9002, latencyMs: 50,
            assignedDeviceId: nil, device: nil, tally: .none, audio: AudioChannelState(),
            telemetryHistory: [], previewMode: .obsLiveFrame, streamUrlOverride: nil, transportType: .webrtc
        )
        check(rtcSlot.obsInputName == "CAM 2 — PhoneWeb", "WebRTC OBS input name uses broadcast CAM slot format isolated from SRT")

        check(CloudflareTunnelUrlParser.extractQuickTunnelOrigin(from: "Posting to https://api.trycloudflare.com/tunnel") == nil, "Rejects api.trycloudflare.com")
        check(CloudflareTunnelUrlParser.extractQuickTunnelOrigin(from: "| https://alpha-studio-123.trycloudflare.com |") == "https://alpha-studio-123.trycloudflare.com", "Extracts valid quick tunnel URL")

        let obsTel = ObsReceiverTelemetry(
            framesDecoded: 90, audioPacketsReceived: 120, audioLevel: 0.35,
            width: 1920, height: 1080, fps: 30, bitrateKbps: 4200,
            rttMs: 12, packetLoss: 0, connectionState: "connected", updatedAt: now
        )
        check(obsTel.isReceivingVideo && obsTel.isReceivingAudio, "OBS receiver telemetry confirms real video + audio")
        let obsDead = ObsReceiverTelemetry(
            framesDecoded: 0, audioPacketsReceived: 0, audioLevel: 0,
            width: 0, height: 0, fps: 0, bitrateKbps: 0,
            rttMs: 0, packetLoss: 0, connectionState: "disconnected", updatedAt: now
        )
        check(!obsDead.isReceivingVideo && !obsDead.isReceivingAudio, "OBS receiver telemetry false when zero frames/audio")

        let parsedRailway = QrPairingUrlParser.parse("\(CloudflareTunnelUrlParser.defaultRailwayCloudUrl)/pair/TOK_RAILWAY")
        check(parsedRailway?.token == "TOK_RAILWAY" && parsedRailway?.signalBaseUrl == CloudflareTunnelUrlParser.defaultRailwayCloudUrl, "Parses default Railway Cloud pairing URL cleanly")
        check(!CloudflareTunnelUrlParser.defaultRailwayCloudUrl.contains("trycloudflare.com"), "Default Cloud URL never points to temporary trycloudflare tunnel")

        if failures > 0 {
            fputs("MacCompanionTests FAILED with \(failures) failure(s)\n", stderr)
            exit(1)
        }
        print("All MacCompanionTests passed!")
    }
}
