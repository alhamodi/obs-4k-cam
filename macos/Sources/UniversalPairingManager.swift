import Foundation

@MainActor
final class UniversalPairingManager: ObservableObject {
    static let defaultRailwayCloudUrl = CloudflareTunnelUrlParser.defaultRailwayCloudUrl

    @Published var isHubRunning = false
    @Published var localPort: Int = 9440
    @Published var tunnelHttpsUrl: String? = nil
    @Published var tunnelStatusText: String = "Cloud Signaling Configured"
    @Published var hubError: String? = nil
    @Published var turnConfigured: Bool = false
    @Published var cloudBackendUrl: String = UserDefaults.standard.string(forKey: "cloudSignalingUrl") ?? defaultRailwayCloudUrl {
        didSet {
            UserDefaults.standard.set(cloudBackendUrl, forKey: "cloudSignalingUrl")
        }
    }
    @Published var activeSessions: [PairingSessionInfo] = []

    private var serverProcess: Process?
    private var tunnelProcess: Process?
    private var adminToken: String = ""
    private var cloudApiKey: String = KeychainStore.loadCloudApiKey()
    private var stdoutPipe: Pipe?
    private var tunnelStderrPipe: Pipe?
    private let localhostSession: URLSession
    private let cloudSession: URLSession

    init() {
        let localCfg = URLSessionConfiguration.ephemeral
        localCfg.connectionProxyDictionary = [:]
        localCfg.timeoutIntervalForRequest = 8
        self.localhostSession = URLSession(configuration: localCfg)

        let cloudCfg = URLSessionConfiguration.ephemeral
        cloudCfg.timeoutIntervalForRequest = 10
        self.cloudSession = URLSession(configuration: cloudCfg)
    }

    deinit {
        serverProcess?.terminate()
        tunnelProcess?.terminate()
    }

    var normalizedCloudBaseUrl: String? {
        let raw = cloudBackendUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard raw.lowercased().hasPrefix("https://") || raw.lowercased().hasPrefix("http://") else {
            return nil
        }
        return raw.hasSuffix("/") ? String(raw.dropLast()) : raw
    }

    var isUsingCloudBackend: Bool {
        normalizedCloudBaseUrl != nil && !cloudApiKey.isEmpty
    }

    func updateCloudCredentials(url: String, apiKey: String) {
        cloudBackendUrl = url.trimmingCharacters(in: .whitespacesAndNewlines)
        cloudApiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        _ = KeychainStore.saveCloudApiKey(cloudApiKey)
        if let base = normalizedCloudBaseUrl {
            stopHub()
            tunnelStatusText = cloudApiKey.isEmpty
                ? "Cloud URL Set — Enter Admin Token in Settings"
                : "Cloud Signaling: \(base)"
        }
    }

    func savedCloudApiKey() -> String {
        cloudApiKey
    }

    func stopHub() {
        stdoutPipe?.fileHandleForReading.readabilityHandler = nil
        tunnelStderrPipe?.fileHandleForReading.readabilityHandler = nil
        if let t = tunnelProcess, t.isRunning { t.terminate() }
        if let s = serverProcess, s.isRunning { s.terminate() }
        tunnelProcess = nil
        serverProcess = nil
        isHubRunning = false
        tunnelHttpsUrl = nil
        activeSessions.removeAll()
    }

    func startHubIfNeeded() async {
        if let base = normalizedCloudBaseUrl {
            if cloudApiKey.isEmpty {
                stopHub()
                hubError = "Cloud API Key (STUDIO_ADMIN_TOKEN) required for \(base)"
                tunnelStatusText = "Cloud URL Set — Enter Admin Token in Settings"
                return
            }
            await checkCloudHealth(base: base)
            return
        }
        if isHubRunning && serverProcess?.isRunning == true { return }
        guard let pythonPath = resolvePythonPath(), let scriptPath = resolveSignalingScriptPath() else {
            hubError = "Python 3 or signaling_server.py not found"
            return
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: pythonPath)
        proc.arguments = [scriptPath]
        var env = ProcessInfo.processInfo.environment
        env["HOST"] = "127.0.0.1"
        env["PORT"] = "\(localPort)"
        env["PYTHONUNBUFFERED"] = "1"
        proc.environment = env

        let outPipe = Pipe()
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice

        outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty, let line = String(data: chunk, encoding: .utf8) else { return }
            for sub in line.split(separator: "\n") {
                if let data = String(sub).data(using: .utf8),
                   let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   (obj["ready"] as? Bool) == true,
                   let actualPort = obj["port"] as? Int,
                   let tok = obj["adminToken"] as? String {
                    Task { @MainActor in
                        self?.localPort = actualPort
                        self?.adminToken = tok
                        self?.isHubRunning = true
                        self?.hubError = nil
                        self?.startCloudflaredTunnelIfAvailable(port: actualPort)
                    }
                }
            }
        }

        proc.terminationHandler = { [weak self] _ in
            Task { @MainActor in
                self?.isHubRunning = false
            }
        }

        stdoutPipe = outPipe
        serverProcess = proc
        do {
            try proc.run()
            for _ in 0..<25 {
                if isHubRunning { break }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        } catch {
            hubError = error.localizedDescription
        }
    }

    private func checkCloudHealth(base: String) async {
        guard let url = URL(string: "\(base)/healthz") else { return }
        do {
            let (data, resp) = try await cloudSession.data(from: url)
            if let http = resp as? HTTPURLResponse, http.statusCode == 200,
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               (obj["ok"] as? Bool) == true {
                isHubRunning = true
                hubError = nil
                turnConfigured = (obj["turnConfigured"] as? Bool) ?? false
                tunnelStatusText = turnConfigured
                    ? "Cloud HTTPS + TURN Active: \(base)"
                    : "Cloud HTTPS Active (STUN): \(base)"
            } else {
                hubError = "Cloud signaling /healthz returned non-200"
            }
        } catch {
            hubError = "Cloud signaling unreachable: \(error.localizedDescription)"
        }
    }

    private func startCloudflaredTunnelIfAvailable(port: Int) {
        guard tunnelProcess?.isRunning != true else { return }
        let candidates = ["/opt/homebrew/bin/cloudflared", "/usr/local/bin/cloudflared"]
        guard let cfPath = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            tunnelStatusText = "Local HTTP Only (Install cloudflared or configure Cloud URL)"
            return
        }

        tunnelStatusText = "Starting Cloudflare Quick Tunnel…"
        let tp = Process()
        tp.executableURL = URL(fileURLWithPath: cfPath)
        tp.arguments = ["tunnel", "--url", "http://127.0.0.1:\(port)", "--no-autoupdate"]
        let errPipe = Pipe()
        tp.standardInput = FileHandle.nullDevice
        tp.standardOutput = FileHandle.nullDevice
        tp.standardError = errPipe

        errPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty, let text = String(data: chunk, encoding: .utf8) else { return }
            if let urlStr = CloudflareTunnelUrlParser.extractQuickTunnelOrigin(from: text) {
                Task { @MainActor in
                    self?.tunnelHttpsUrl = urlStr
                    self?.tunnelStatusText = "HTTPS Live: \(urlStr)"
                }
            } else if text.contains("failed to request quick Tunnel") || text.contains("x509:") {
                Task { @MainActor in
                    if self?.tunnelHttpsUrl == nil {
                        self?.tunnelStatusText = "Tunnel Blocked (Local HTTP / Cloud URL Recommended)"
                    }
                }
            }
        }

        tunnelStderrPipe = errPipe
        tunnelProcess = tp
        try? tp.run()
    }

    private func activeApiEndpointAndAuth() -> (base: String, auth: String, session: URLSession)? {
        if let cloud = normalizedCloudBaseUrl, !cloudApiKey.isEmpty {
            return (cloud, cloudApiKey, cloudSession)
        }
        guard isHubRunning, !adminToken.isEmpty else { return nil }
        return ("http://127.0.0.1:\(localPort)", adminToken, localhostSession)
    }

    func createPairingSession(
        forSlot slot: CameraSlot,
        studioName: String = "OBS 4K Cam Studio",
        hostIp: String,
        ttlSeconds: Int = 300
    ) async throws -> PairingSessionInfo {
        await startHubIfNeeded()
        guard let ctx = activeApiEndpointAndAuth() else {
            throw NSError(domain: "UniversalPairing", code: -1, userInfo: [NSLocalizedDescriptionKey: hubError ?? "Signaling server unavailable"])
        }

        guard let url = URL(string: "\(ctx.base)/api/sessions") else {
            throw URLError(.badURL)
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(ctx.auth, forHTTPHeaderField: "X-Studio-Auth")
        let body: [String: Any] = [
            "slotId": slot.id,
            "slotNumber": slot.slotNumber,
            "cameraName": slot.customName,
            "studioName": studioName,
            "srtHost": hostIp,
            "srtPort": slot.srtPort,
            "ttlSeconds": ttlSeconds
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await ctx.session.data(for: req)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 201 else {
            throw NSError(domain: "UniversalPairing", code: -2, userInfo: [NSLocalizedDescriptionKey: "Failed to create QR pairing session"])
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let token = json["token"] as? String else {
            throw NSError(domain: "UniversalPairing", code: -3, userInfo: [NSLocalizedDescriptionKey: "Invalid pairing response"])
        }

        let lanIp = hostIp.isEmpty ? "127.0.0.1" : hostIp
        let localPairUrl = isUsingCloudBackend
            ? "\(ctx.base)/pair/\(token)"
            : "http://\(lanIp):\(localPort)/pair/\(token)"
        let publicPairUrl: String
        if let cloud = normalizedCloudBaseUrl, !cloudApiKey.isEmpty {
            publicPairUrl = "\(cloud)/pair/\(token)"
        } else if let tunnel = tunnelHttpsUrl, !tunnel.isEmpty {
            publicPairUrl = "\(tunnel)/pair/\(token)"
        } else {
            publicPairUrl = localPairUrl
        }

        let receiverBase = ctx.base
        let expiresSec = json["expiresInSeconds"] as? Int ?? ttlSeconds
        let info = PairingSessionInfo(
            token: token,
            slotId: slot.id,
            slotNumber: slot.slotNumber,
            cameraName: slot.customName,
            publicPairUrl: publicPairUrl,
            localPairUrl: localPairUrl,
            srtDeepLink: (json["srtDeepLink"] as? String) ?? "obs4kcam://pair?host=\(lanIp)&port=\(slot.srtPort)&name=\(slot.customName)&token=\(token)",
            receiverStudioUrl: "\(receiverBase)/receiver.html?token=\(token)&role=studio&peerId=wall-\(slot.id)",
            receiverObsUrl: "\(receiverBase)/receiver.html?token=\(token)&role=obs&peerId=obs-\(slot.id)",
            expiresAt: Date().addingTimeInterval(TimeInterval(expiresSec)),
            status: (json["status"] as? String) ?? "waiting",
            phoneConnected: false,
            phoneDeviceName: nil,
            transport: .webrtc,
            obsTelemetry: nil
        )
        activeSessions.removeAll { $0.slotId == slot.id }
        activeSessions.insert(info, at: 0)
        return info
    }

    func revokeSession(token: String) async {
        guard let ctx = activeApiEndpointAndAuth(),
              let url = URL(string: "\(ctx.base)/api/sessions/\(token)/revoke") else {
            return
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(ctx.auth, forHTTPHeaderField: "X-Studio-Auth")
        _ = try? await ctx.session.data(for: req)
        activeSessions.removeAll { $0.token == token }
    }

    func pollSessionStates() async {
        guard let ctx = activeApiEndpointAndAuth(),
              let url = URL(string: "\(ctx.base)/api/sessions") else {
            return
        }
        var req = URLRequest(url: url)
        req.setValue(ctx.auth, forHTTPHeaderField: "X-Studio-Auth")
        guard let (data, _) = try? await ctx.session.data(for: req),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = json["sessions"] as? [[String: Any]] else {
            return
        }

        for item in list {
            guard let tok = item["token"] as? String,
                  let idx = activeSessions.firstIndex(where: { $0.token == tok }) else { continue }
            activeSessions[idx].status = (item["status"] as? String) ?? activeSessions[idx].status
            activeSessions[idx].phoneConnected = (item["phoneConnected"] as? Bool) ?? false
            activeSessions[idx].phoneDeviceName = item["phoneDeviceName"] as? String
            if let obsObj = item["obsTelemetry"] as? [String: Any] {
                activeSessions[idx].obsTelemetry = ObsReceiverTelemetry(
                    framesDecoded: obsObj["framesDecoded"] as? Int ?? 0,
                    audioPacketsReceived: obsObj["audioPacketsReceived"] as? Int ?? 0,
                    audioLevel: obsObj["audioLevel"] as? Double ?? 0.0,
                    width: obsObj["width"] as? Int ?? 0,
                    height: obsObj["height"] as? Int ?? 0,
                    fps: obsObj["fps"] as? Int ?? 0,
                    bitrateKbps: obsObj["bitrateKbps"] as? Int ?? 0,
                    rttMs: obsObj["rttMs"] as? Int ?? 0,
                    packetLoss: obsObj["packetLoss"] as? Int ?? 0,
                    connectionState: obsObj["connectionState"] as? String ?? "new",
                    updatedAt: Date()
                )
            }
        }
    }

    private func resolvePythonPath() -> String? {
        let candidates = [
            "/Library/Frameworks/Python.framework/Versions/3.10/bin/python3",
            "/opt/homebrew/bin/python3",
            "/usr/bin/python3"
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private func resolveSignalingScriptPath() -> String? {
        if let resPath = Bundle.main.resourcePath {
            let bundled = (resPath as NSString).appendingPathComponent("web/server/signaling_server.py")
            if FileManager.default.fileExists(atPath: bundled) {
                return bundled
            }
        }
        let cwd = FileManager.default.currentDirectoryPath
        let devPaths = [
            "\(cwd)/web/server/signaling_server.py",
            "\(cwd)/../web/server/signaling_server.py"
        ]
        return devPaths.first { FileManager.default.fileExists(atPath: $0) }
    }
}
