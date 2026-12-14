import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum MacThemeMode: String, CaseIterable, Identifiable {
    case dark
    case light
    case system
    var id: String { rawValue }
}

private final class StudioResponderBridge: @unchecked Sendable {
    private let lock = NSLock()
    private var studioState: ObsStudioState?
    private var inputNamesByDeviceId: [String: String] = [:]

    func update(studioState: ObsStudioState?, slots: [CameraSlot]) {
        lock.lock()
        self.studioState = studioState
        var map: [String: String] = [:]
        for slot in slots {
            if let devId = slot.assignedDeviceId, !devId.isEmpty {
                map[devId] = slot.obsInputName
            }
        }
        self.inputNamesByDeviceId = map
        lock.unlock()
    }

    func tallyReply(for device: ConnectedDevice) -> (TallyState, Bool, Bool) {
        lock.lock()
        let state = studioState
        let mappedInput = inputNamesByDeviceId[device.id] ?? device.obsInputName
        lock.unlock()
        guard let state else { return (.none, false, false) }
        return (state.snapshot.tally(forSourceName: mappedInput), state.snapshot.isStreaming, state.snapshot.isRecording)
    }
}

@MainActor
final class StudioViewModel: ObservableObject {
    @AppStorage("mac_srt_port") var srtPort: Int = 9000 {
        didSet { responder.srtPort = srtPort }
    }
    @AppStorage("mac_latency_ms") var latencyMs: Int = 50
    @AppStorage("mac_theme_mode") var themeModeRaw: String = MacThemeMode.dark.rawValue
    @AppStorage("mac_lang_ar") var isArabic: Bool = true
    @AppStorage("mac_obs_ws_port") var obsWsPort: Int = 4455

    @Published var selectedSection: StudioSection = .studio
    @Published var wallMode: StudioWallMode = .four
    @Published var slots: [CameraSlot] = CameraRegistryEngine.defaultSlots(count: 4)
    @Published var selectedSlotId: String = "cam-1"
    @Published var conflicts: [SlotConflict] = []

    @Published var interfaces: [MacNetworkInterface] = []
    @Published var selectedIp: String = ""
    @Published var obsWsPassword: String = ""
    @Published var passwordSavedInKeychain: Bool = false
    @Published var discoveryActive: Bool = false
    @Published var discoveryBindError: String? = nil
    @Published var obsStatusMessage: String = ""
    @Published var obsLastError: String? = nil
    @Published var obsConnectionBusy: Bool = false
    @Published var obsTestInProgress: Bool = false
    @Published var obsConnectionState: ObsConnectionState = .disconnected
    @Published var obsLastConnectedAt: Date? = nil
    @Published var obsDiagnosticDetail: String = ""
    @Published var obsStudioState: ObsStudioState? = nil
    @Published var selectedTransitionName: String = "Cut"
    @Published var transitionDurationMs: Int = 300
    @Published var firewallSummary: String = ""
    @Published var udpPortAvailable: Bool = true
    @Published var eventLog: [StudioEvent] = []
    @Published var systemPerf: SystemPerformanceSnapshot = SystemPerformanceMonitor.capture()
    @Published var virtualCameraStatus: VirtualCameraInstallState = VirtualCameraExtensionInspector.inspectStatus()

    // v3.2 Universal QR & WebRTC Connect
    @Published var showAddCameraSheet: Bool = false
    @Published var activeQrSession: PairingSessionInfo? = nil
    @Published var autoSyncObsOnPair: Bool = true
    @Published var qrTransportMode: CameraTransportType = .webrtc
    @Published var qrError: String? = nil
    @Published var qrCopiedLink: Bool = false
    @Published var cloudUrlInput: String = ""
    @Published var cloudApiKeyInput: String = ""
    @Published var cloudSettingsNotice: String? = nil

    let previewManager = SrtVideoPreviewManager()
    let pairingManager = UniversalPairingManager()

    private let responder = UdpDiscoveryResponder()
    private let commandQueue = RemoteCommandQueue()
    private let bridge = StudioResponderBridge()
    private var timer: Timer?
    private var terminateObserver: NSObjectProtocol?
    private var tickCount = 0

    var themeMode: MacThemeMode {
        get { MacThemeMode(rawValue: themeModeRaw) ?? .dark }
        set { themeModeRaw = newValue.rawValue }
    }

    var selectedSlot: CameraSlot? {
        slots.first(where: { $0.id == selectedSlotId }) ?? slots.first
    }

    var liveCamerasCount: Int {
        slots.filter { $0.connectionState == .live }.count
    }

    var discoveredCamerasCount: Int {
        slots.filter { $0.device != nil }.count
    }

    init() {
        let savedPass = KeychainStore.loadObsPassword()
        obsWsPassword = savedPass
        passwordSavedInKeychain = !savedPass.isEmpty
        cloudUrlInput = pairingManager.cloudBackendUrl
        cloudApiKeyInput = pairingManager.savedCloudApiKey()

        refreshInterfaces()
        recomputeConflicts()
        syncLifecycleStates()

        responder.srtPort = srtPort
        responder.tallyProvider = { [bridge] device in
            bridge.tallyReply(for: device)
        }
        responder.commandProvider = { [commandQueue] device in
            commandQueue.activeCommand(forDeviceId: device.id)
        }
        responder.onBindStatus = { [weak self] active, err in
            Task { @MainActor in
                self?.discoveryActive = active
                self?.discoveryBindError = err
                self?.logEvent(
                    category: "DISCOVERY",
                    message: active ? "UDP 9001 Discovery Hub active" : "UDP 9001 bind error: \(err ?? "-")",
                    isError: !active
                )
            }
        }
        responder.onClientPing = { [weak self] senderIp in
            Task { @MainActor in
                self?.logEvent(category: "DISCOVERY", message: "Discover ping from \(senderIp)")
            }
        }
        responder.onDeviceHeartbeat = { [weak self] device in
            Task { @MainActor in
                self?.handleHeartbeat(device)
            }
        }
        responder.start()

        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.tickCount += 1
                self.pruneExpiredDevices()
                self.systemPerf = SystemPerformanceMonitor.capture()
                self.syncLifecycleStates()
                if self.tickCount % 2 == 0 {
                    self.refreshInterfaces()
                    await self.pairingManager.pollSessionStates()
                    if let tok = self.activeQrSession?.token,
                       let updated = self.pairingManager.activeSessions.first(where: { $0.token == tok }) {
                        self.activeQrSession = updated
                    }
                    await self.pollObsSilently()
                }
                await self.refreshDirectObsFrames()
            }
        }

        Task {
            await self.pairingManager.startHubIfNeeded()
        }

        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.cleanup()
            }
        }
    }

    deinit {
        timer?.invalidate()
        responder.stop()
        if let obs = terminateObserver {
            NotificationCenter.default.removeObserver(obs)
        }
    }

    func cleanup() {
        timer?.invalidate()
        timer = nil
        responder.stop()
        previewManager.stopAll()
        pairingManager.stopHub()
    }

    // MARK: - Universal QR Pairing & WebRTC Receiver

    func openAddCameraQrSheet(forSlot explicitSlot: CameraSlot? = nil) {
        let target = explicitSlot
            ?? slots.first(where: { $0.connectionState == .disconnected && $0.activePairingToken == nil })
            ?? selectedSlot
            ?? slots.first
        if let target {
            selectedSlotId = target.id
        }
        showAddCameraSheet = true
        Task { await generateQrPairingSession(forSlotId: target?.id) }
    }

    func generateQrPairingSession(forSlotId slotId: String? = nil) async {
        let targetId = slotId ?? selectedSlotId
        guard let idx = slots.firstIndex(where: { $0.id == targetId }) else { return }
        qrError = nil
        let hostIp = selectedIp.isEmpty ? "127.0.0.1" : selectedIp
        do {
            let info = try await pairingManager.createPairingSession(
                forSlot: slots[idx],
                studioName: Host.current().localizedName ?? "OBS 4K Cam Studio",
                hostIp: hostIp,
                ttlSeconds: 300
            )
            slots[idx].transportType = qrTransportMode
            slots[idx].activePairingToken = info.token
            slots[idx].webrtcReceiverUrl = info.receiverStudioUrl
            slots[idx].obsBrowserReceiverUrl = info.receiverObsUrl
            activeQrSession = info
            logEvent(category: "QR", message: "Issued QR pairing session for CAM \(slots[idx].slotNumber) (\(qrTransportMode.rawValue))")
            syncLifecycleStates()
            if autoSyncObsOnPair && obsStudioState != nil {
                addOrUpdateCameraInObs(slot: slots[idx])
            }
        } catch {
            qrError = error.localizedDescription
            logEvent(category: "QR", message: "QR creation failed: \(error.localizedDescription)", isError: true)
        }
    }

    func saveCloudSignalingSettings() {
        pairingManager.updateCloudCredentials(url: cloudUrlInput, apiKey: cloudApiKeyInput)
        cloudSettingsNotice = pairingManager.isUsingCloudBackend
            ? (isArabic ? "تم حفظ خادم الإشارات السحابي ومفتاح Keychain" : "Cloud Signaling URL & API Key saved to Keychain")
            : (isArabic ? "تم التبديل إلى الوضع المحلي (بدون خادم سحابي)" : "Switched to Local Signaling Hub")
        Task { await pairingManager.startHubIfNeeded() }
    }

    func clearCloudSignalingSettings() {
        cloudUrlInput = ""
        cloudApiKeyInput = ""
        _ = KeychainStore.deleteCloudApiKey()
        pairingManager.updateCloudCredentials(url: "", apiKey: "")
        cloudSettingsNotice = isArabic ? "تم مسح إعدادات الخادم السحابي" : "Cloud Signaling settings cleared"
        Task { await pairingManager.startHubIfNeeded() }
    }

    func revokeActiveQrSession() async {
        guard let sess = activeQrSession else { return }
        await pairingManager.revokeSession(token: sess.token)
        if let idx = slots.firstIndex(where: { $0.id == sess.slotId }) {
            let inputToRemove = slots[idx].obsBoundInputName ?? slots[idx].obsInputName
            slots[idx].activePairingToken = nil
            slots[idx].webrtcReceiverUrl = nil
            slots[idx].obsBrowserReceiverUrl = nil
            slots[idx].webrtcStats = nil
            slots[idx].obsTelemetry = nil
            slots[idx].obsBoundInputName = nil
            if obsStudioState != nil {
                let pass = obsWsPassword
                let port = obsWsPort
                Task { try? await ObsWebSocketClient.removeCamera(inputName: inputToRemove, wsPort: port, password: pass) }
            }
        }
        activeQrSession = nil
        logEvent(category: "QR", message: "Revoked pairing session & cleaned OBS source for \(sess.cameraName)")
        syncLifecycleStates()
    }

    func ingestWebRtcTelemetry(slotId: String, telemetry: WebRtcTelemetry) {
        guard let idx = slots.firstIndex(where: { $0.id == slotId }) else { return }
        let wasLive = slots[idx].connectionState == .live
        slots[idx].webrtcStats = telemetry
        slots[idx].diagnostics.decodedFps = Double(telemetry.fps)
        slots[idx].diagnostics.rttMs = telemetry.rttMs
        slots[idx].diagnostics.packetLoss = telemetry.packetLoss
        if let lf = telemetry.lastFrameAt {
            slots[idx].diagnostics.lastFrameAt = lf
        }
        slots[idx].diagnostics.decoderStatus = telemetry.framesDecoded > 0 ? "WebRTC Hardware Video" : telemetry.connectionState
        let pt = TelemetryPoint(mbps: Double(telemetry.bitrateKbps) / 1000.0, fps: telemetry.fps, rttMs: telemetry.rttMs)
        slots[idx].telemetryHistory.append(pt)
        if slots[idx].telemetryHistory.count > 60 {
            slots[idx].telemetryHistory.removeFirst(slots[idx].telemetryHistory.count - 60)
        }
        syncLifecycleStates()
        if !wasLive && slots[idx].connectionState == .live {
            logEvent(category: "WEBRTC", message: "CAM \(slots[idx].slotNumber) is LIVE via WebRTC (\(telemetry.width)x\(telemetry.height)@\(telemetry.fps))")
            if autoSyncObsOnPair && obsStudioState != nil {
                addOrUpdateCameraInObs(slot: slots[idx])
            }
        }
    }

    // MARK: - Slots & Lifecycle

    func addCameraSlot() {
        slots = CameraRegistryEngine.addSlot(to: slots, latencyMs: latencyMs)
        recomputeConflicts()
        syncLifecycleStates()
        logEvent(category: "CAMERA", message: "Added CAM \(slots.count) on SRT :\(slots.last?.srtPort ?? 9000)")
    }

    func removeSlot(id: String) {
        guard slots.count > CameraRegistryEngine.minSlots else { return }
        previewManager.stopReceiver(slotId: id)
        slots.removeAll { $0.id == id }
        if selectedSlotId == id, let first = slots.first {
            selectedSlotId = first.id
        }
        recomputeConflicts()
        syncLifecycleStates()
    }

    func syncSlotPortChange(at index: Int) {
        guard slots.indices.contains(index) else { return }
        if index == 0 { srtPort = slots[0].srtPort }
        if previewManager.runningSlotIds.contains(slots[index].id) {
            let slot = slots[index]
            previewManager.startReceiver(
                slotId: slot.id,
                slotNumber: slot.slotNumber,
                port: slot.srtPort,
                latencyMs: slot.latencyMs,
                enableObsRelay: slot.routingMode == .studioRelay
            )
        }
        recomputeConflicts()
        syncLifecycleStates()
    }

    func reconfigureSlotRouting(at index: Int) {
        guard slots.indices.contains(index) else { return }
        let slot = slots[index]
        if slot.routingMode == .directObs {
            previewManager.stopReceiver(slotId: slot.id)
            logEvent(category: "CAMERA", message: "CAM \(slot.slotNumber) switched to Direct OBS Listener on :\(slot.srtPort)")
        } else if previewManager.runningSlotIds.contains(slot.id) {
            previewManager.startReceiver(
                slotId: slot.id,
                slotNumber: slot.slotNumber,
                port: slot.srtPort,
                latencyMs: slot.latencyMs,
                enableObsRelay: true
            )
            logEvent(category: "CAMERA", message: "CAM \(slot.slotNumber) switched to Studio Relay (:\(slot.srtPort) → :\(slot.relayPort))")
        }
        syncLifecycleStates()
    }

    func toggleIngestReceiver(forSlot slot: CameraSlot) {
        if previewManager.runningSlotIds.contains(slot.id) {
            previewManager.stopReceiver(slotId: slot.id)
            logEvent(category: "INGEST", message: "Stopped SRT ingest for CAM \(slot.slotNumber)")
        } else {
            previewManager.startReceiver(
                slotId: slot.id,
                slotNumber: slot.slotNumber,
                port: slot.srtPort,
                latencyMs: slot.latencyMs,
                enableObsRelay: slot.routingMode == .studioRelay
            )
            logEvent(category: "INGEST", message: "Started SRT ingest on :\(slot.srtPort) (relay=\(slot.routingMode == .studioRelay ? ":\(slot.relayPort)" : "off"))")
        }
        syncLifecycleStates()
    }

    func recomputeConflicts() {
        conflicts = CameraRegistryValidator.detectConflicts(slots: slots)
    }

    private func handleHeartbeat(_ device: ConnectedDevice) {
        let prevSlots = slots
        guard let idx = CameraRegistryEngine.ingestHeartbeat(device, into: &slots) else { return }
        if prevSlots.count != slots.count || prevSlots[idx].device == nil {
            logEvent(category: "DISCOVERY", message: "Discovered CAM \(slots[idx].slotNumber): \(device.name) (\(device.platform) \(device.ip))")
        }
        recomputeConflicts()
        syncLifecycleStates()
    }

    private func pruneExpiredDevices() {
        let expired = CameraRegistryEngine.expireStaleDevices(in: &slots, timeoutSeconds: 10.0)
        if !expired.isEmpty {
            for dev in expired {
                logEvent(category: "DISCOVERY", message: "Heartbeat lost for \(dev.name) (\(dev.ip))", isError: true)
            }
            syncLifecycleStates()
        }
    }

    private func syncLifecycleStates() {
        let now = Date()
        for idx in slots.indices {
            let slotId = slots[idx].id
            let isRunning = previewManager.runningSlotIds.contains(slotId)
            let lastFrame = previewManager.lastFrameAtBySlot[slotId]
            let decErr = previewManager.decoderErrors[slotId]
            let decFps = previewManager.measuredFpsBySlot[slotId] ?? 0.0
            let hasHb = slots[idx].device != nil && now.timeIntervalSince(slots[idx].device!.lastSeen) <= 10.0
            let sessionForSlot = slots[idx].activePairingToken.flatMap { tok in
                pairingManager.activeSessions.first(where: { $0.token == tok })
            }
            let wStats = slots[idx].webrtcStats

            let state = CameraLifecycleEngine.evaluateState(
                hasRecentHeartbeat: hasHb,
                isReceiverRunning: isRunning,
                lastBytesAt: lastFrame,
                lastFrameAt: lastFrame,
                hasError: decErr != nil,
                routingMode: slots[idx].routingMode,
                obsVerification: slots[idx].obsVerification,
                previouslyConnected: slots[idx].isConnected,
                transportType: slots[idx].transportType,
                webrtcFramesDecoded: wStats?.framesDecoded ?? 0,
                webrtcLastFrameAt: wStats?.lastFrameAt,
                webrtcPhoneConnected: sessionForSlot?.phoneConnected ?? false,
                hasActivePairingSession: sessionForSlot != nil,
                now: now
            )
            slots[idx].connectionState = state
            slots[idx].obsTelemetry = sessionForSlot?.obsTelemetry
            if let obsTel = sessionForSlot?.obsTelemetry, obsTel.isReceivingVideo {
                slots[idx].diagnostics.obsSourceStatus = "OBS Live \(obsTel.width)x\(obsTel.height)@\(obsTel.fps) • Audio \(obsTel.isReceivingAudio ? "OK" : "0 pkt")"
            }
            slots[idx].diagnostics.lastFrameAt = lastFrame
            slots[idx].diagnostics.decodedFps = decFps
            slots[idx].diagnostics.lastError = decErr
            slots[idx].diagnostics.decoderStatus = isRunning ? "Running" : "Stopped"
            slots[idx].diagnostics.srtStatus = isRunning ? "Listening :\(slots[idx].srtPort)" : (slots[idx].routingMode == .directObs ? "OBS Direct :\(slots[idx].srtPort)" : "Idle")
            slots[idx].diagnostics.relayPort = slots[idx].relayPort
            slots[idx].diagnostics.effectiveObsInputUrl = slots[idx].effectiveObsInputUrl

            if let obs = obsStudioState?.snapshot {
                slots[idx].tally = obs.tally(forSourceName: slots[idx].obsInputName)
            } else {
                slots[idx].tally = .none
            }
            if let obsAudio = obsStudioState?.audioInputs[slots[idx].obsInputName] {
                slots[idx].audio.volumeDb = obsAudio.volumeDb
                slots[idx].audio.isMuted = obsAudio.isMuted
                slots[idx].audio.syncOffsetMs = obsAudio.syncOffsetMs
            }
        }
        bridge.update(studioState: obsStudioState, slots: slots)
    }

    // MARK: - Remote Camera Operator

    func sendRemoteCommand(to slot: CameraSlot, payload: String) {
        guard let devId = slot.assignedDeviceId, !devId.isEmpty else { return }
        let cmd = commandQueue.enqueue(deviceId: devId, payload: payload)
        logEvent(category: "OPERATOR", message: "Command #\(cmd.id) → CAM \(slot.slotNumber): \(payload)")
    }

    // MARK: - Verified Native OBS Integration

    func provisionAllObsScenes() {
        let pass = obsWsPassword
        let port = obsWsPort
        let currentSlots = slots
        obsConnectionBusy = true
        Task {
            do {
                try await ObsWebSocketClient.setStudioModeEnabled(true, wsPort: port, password: pass)
                for slot in currentSlots {
                    let v = try await ObsWebSocketClient.addOrUpdateCamera(
                        sceneName: slot.obsSceneName,
                        inputName: slot.obsInputName,
                        srtUrl: slot.effectiveObsInputUrl,
                        wsPort: port,
                        password: pass
                    )
                    applyVerification(v, forSlotId: slot.id)
                }
                obsLastError = nil
                obsConnectionState = .connected
                obsLastConnectedAt = Date()
                obsStatusMessage = isArabic ? "تم ربط والتحقق من جميع الكاميرات في OBS" : "Provisioned and verified all cameras in OBS"
                logEvent(category: "OBS", message: "Provisioned \(currentSlots.count) OBS camera scenes without duplicates")
                await pollObsSilently()
            } catch {
                recordObsError(error)
            }
            obsConnectionBusy = false
        }
    }

    func addOrUpdateCameraInObs(slot: CameraSlot) {
        let pass = obsWsPassword
        let port = obsWsPort
        obsConnectionBusy = true
        Task {
            do {
                let v: ObsMediaVerification
                if slot.transportType == .webrtc, let rxUrl = slot.obsBrowserReceiverUrl, !rxUrl.isEmpty {
                    v = try await ObsWebSocketClient.addOrUpdateWebRtcCamera(
                        sceneName: slot.obsSceneName,
                        inputName: slot.obsInputName,
                        previousInputName: slot.obsBoundInputName,
                        receiverUrl: rxUrl,
                        wsPort: port,
                        password: pass
                    )
                } else {
                    v = try await ObsWebSocketClient.addOrUpdateCamera(
                        sceneName: slot.obsSceneName,
                        inputName: slot.obsInputName,
                        srtUrl: slot.effectiveObsInputUrl,
                        wsPort: port,
                        password: pass
                    )
                }
                if let idx = slots.firstIndex(where: { $0.id == slot.id }) {
                    slots[idx].obsBoundInputName = slot.obsInputName
                }
                applyVerification(v, forSlotId: slot.id)
                obsLastError = nil
                obsConnectionState = .connected
                obsLastConnectedAt = Date()
                obsStatusMessage = "OBS synced: \(slot.obsInputName) (\(v.mediaState))"
                logEvent(category: "OBS", message: "Verified \"\(slot.obsInputName)\" in \"\(slot.obsSceneName)\" state=\(v.mediaState)")
                await pollObsSilently()
            } catch {
                recordObsError(error)
            }
            obsConnectionBusy = false
        }
    }

    func restartCameraInObs(slot: CameraSlot) {
        let pass = obsWsPassword
        let port = obsWsPort
        Task {
            do {
                try await ObsWebSocketClient.restartCameraSource(inputName: slot.obsInputName, wsPort: port, password: pass)
                logEvent(category: "OBS", message: "Restarted OBS source \(slot.obsInputName)")
                let v = try await ObsWebSocketClient.verifyCameraSource(sceneName: slot.obsSceneName, inputName: slot.obsInputName, wsPort: port, password: pass)
                applyVerification(v, forSlotId: slot.id)
            } catch {
                recordObsError(error)
            }
        }
    }

    func removeCameraFromObs(slot: CameraSlot) {
        let pass = obsWsPassword
        let port = obsWsPort
        Task {
            do {
                try await ObsWebSocketClient.removeCamera(inputName: slot.obsInputName, wsPort: port, password: pass)
                if let idx = slots.firstIndex(where: { $0.id == slot.id }) {
                    slots[idx].obsVerification = nil
                    slots[idx].diagnostics.obsSourceStatus = "Removed"
                }
                logEvent(category: "OBS", message: "Removed OBS input \(slot.obsInputName)")
                await pollObsSilently()
            } catch {
                recordObsError(error)
            }
        }
    }

    func testSlotConnection(slot: CameraSlot) async {
        recomputeConflicts()
        let portOk = PortChecker.isUdpPortBindable(slot.srtPort)
        logEvent(category: "DIAG", message: "Test CAM \(slot.slotNumber) :\(slot.srtPort) bindable=\(portOk)")
        if obsStudioState != nil {
            if let v = try? await ObsWebSocketClient.verifyCameraSource(sceneName: slot.obsSceneName, inputName: slot.obsInputName, wsPort: obsWsPort, password: obsWsPassword) {
                applyVerification(v, forSlotId: slot.id)
            }
        }
        syncLifecycleStates()
    }

    private func applyVerification(_ v: ObsMediaVerification, forSlotId slotId: String) {
        guard let idx = slots.firstIndex(where: { $0.id == slotId }) else { return }
        slots[idx].obsVerification = v
        slots[idx].diagnostics.obsSourceStatus = v.isHealthyPlaying
            ? "Verified Playing"
            : "\(v.inputExists ? "Exists" : "Missing") / \(v.mediaState)"
        syncLifecycleStates()
    }

    // MARK: - Production Switcher & Audio

    func sendSlotToPreview(_ slot: CameraSlot) {
        selectedSlotId = slot.id
        guard let state = obsStudioState else { return }
        let target = slot.obsSceneName
        guard state.scenes.contains(target) else {
            obsLastError = isArabic ? "المشهد \(target) غير موجود في OBS" : "Scene \(target) not in OBS — click Sync"
            return
        }
        let pass = obsWsPassword
        let port = obsWsPort
        Task {
            do {
                if state.studioModeEnabled {
                    try await ObsWebSocketClient.setPreviewScene(target, wsPort: port, password: pass)
                } else {
                    try await ObsWebSocketClient.setProgramScene(target, wsPort: port, password: pass)
                }
                logEvent(category: "SWITCHER", message: "Preview → \(target)")
                await pollObsSilently()
            } catch {
                recordObsError(error)
            }
        }
    }

    func cutToSlot(_ slot: CameraSlot) {
        selectedSlotId = slot.id
        guard let state = obsStudioState, state.scenes.contains(slot.obsSceneName) else {
            obsLastError = isArabic ? "أنشئ مشهد \(slot.obsSceneName) أولاً" : "Create scene \(slot.obsSceneName) first"
            return
        }
        let pass = obsWsPassword
        let port = obsWsPort
        Task {
            do {
                try await ObsWebSocketClient.setProgramScene(slot.obsSceneName, wsPort: port, password: pass)
                logEvent(category: "SWITCHER", message: "CUT → \(slot.obsSceneName)")
                await pollObsSilently()
            } catch {
                recordObsError(error)
            }
        }
    }

    func selectProgramScene(_ scene: String) {
        let pass = obsWsPassword
        let port = obsWsPort
        Task {
            do {
                try await ObsWebSocketClient.setProgramScene(scene, wsPort: port, password: pass)
                await pollObsSilently()
            } catch {
                recordObsError(error)
            }
        }
    }

    func performCut() {
        guard let target = obsStudioState?.snapshot.previewScene ?? selectedSlot?.obsSceneName else { return }
        let pass = obsWsPassword
        let port = obsWsPort
        Task {
            do {
                try await ObsWebSocketClient.triggerCut(toScene: target, wsPort: port, password: pass)
                logEvent(category: "SWITCHER", message: "CUT → \(target)")
                await pollObsSilently()
            } catch {
                recordObsError(error)
            }
        }
    }

    func performAutoTransition() {
        let pass = obsWsPassword
        let port = obsWsPort
        let tName = selectedTransitionName
        let dur = transitionDurationMs
        Task {
            do {
                try await ObsWebSocketClient.triggerTransition(transitionName: tName, durationMs: dur, wsPort: port, password: pass)
                logEvent(category: "SWITCHER", message: "AUTO (\(tName) \(dur)ms)")
                await pollObsSilently()
            } catch {
                recordObsError(error)
            }
        }
    }

    func toggleObsStream() {
        guard let state = obsStudioState else { return }
        let target = !state.snapshot.isStreaming
        let pass = obsWsPassword
        let port = obsWsPort
        Task {
            do {
                try await ObsWebSocketClient.setStreamActive(target, wsPort: port, password: pass)
                logEvent(category: "OBS", message: target ? "Started OBS Stream" : "Stopped OBS Stream")
                await pollObsSilently()
            } catch {
                recordObsError(error)
            }
        }
    }

    func toggleObsRecord() {
        guard let state = obsStudioState else { return }
        let target = !state.snapshot.isRecording
        let pass = obsWsPassword
        let port = obsWsPort
        Task {
            do {
                try await ObsWebSocketClient.setRecordActive(target, wsPort: port, password: pass)
                logEvent(category: "OBS", message: target ? "Started OBS Recording" : "Stopped OBS Recording")
                await pollObsSilently()
            } catch {
                recordObsError(error)
            }
        }
    }

    func applyObsVolume(slotIndex: Int) {
        guard slots.indices.contains(slotIndex) else { return }
        let name = slots[slotIndex].obsInputName
        let db = slots[slotIndex].audio.volumeDb
        let pass = obsWsPassword
        let port = obsWsPort
        Task {
            do {
                try await ObsWebSocketClient.setInputVolumeDb(inputName: name, db: db, wsPort: port, password: pass)
                logEvent(category: "AUDIO", message: "\(name) → \(String(format: "%.1f", db)) dB")
            } catch {
                recordObsError(error)
            }
        }
    }

    func toggleObsMute(slotIndex: Int) {
        guard slots.indices.contains(slotIndex) else { return }
        let name = slots[slotIndex].obsInputName
        let nextMute = !slots[slotIndex].audio.isMuted
        slots[slotIndex].audio.isMuted = nextMute
        let pass = obsWsPassword
        let port = obsWsPort
        Task {
            do {
                try await ObsWebSocketClient.setInputMute(inputName: name, muted: nextMute, wsPort: port, password: pass)
                logEvent(category: "AUDIO", message: "\(name) → \(nextMute ? "MUTED" : "UNMUTED")")
            } catch {
                recordObsError(error)
            }
        }
    }

    func applyObsSyncOffset(slotIndex: Int) {
        guard slots.indices.contains(slotIndex) else { return }
        let name = slots[slotIndex].obsInputName
        let offset = slots[slotIndex].audio.syncOffsetMs
        let pass = obsWsPassword
        let port = obsWsPort
        Task {
            do {
                try await ObsWebSocketClient.setInputAudioSyncOffset(inputName: name, offsetMs: offset, wsPort: port, password: pass)
                logEvent(category: "AUDIO", message: "\(name) sync → \(offset) ms")
            } catch {
                recordObsError(error)
            }
        }
    }

    // MARK: - Diagnostics, Keychain & Polling

    private func pollObsSilently() async {
        let tracked = slots.map(\.obsInputName)
        do {
            let state = try await ObsWebSocketClient.fetchStudioState(trackedInputs: tracked, wsPort: obsWsPort, password: obsWsPassword)
            obsStudioState = state
            obsConnectionState = .connected
            obsLastConnectedAt = Date()
            obsLastError = nil
            obsDiagnosticDetail = "OBS \(state.snapshot.obsVersion) • WS v\(state.obsWebSocketVersion) • Port \(obsWsPort)"
            if let firstT = state.transitions.first, !state.transitions.contains(selectedTransitionName) {
                selectedTransitionName = firstT
            }
            syncLifecycleStates()
        } catch {
            obsStudioState = nil
            if let wsErr = error as? ObsWebSocketError, wsErr.isAuthIssue {
                obsConnectionState = .authError
            } else {
                obsConnectionState = .disconnected
            }
            obsLastError = error.localizedDescription
            obsDiagnosticDetail = error.localizedDescription
            syncLifecycleStates()
        }
    }

    private func refreshDirectObsFrames() async {
        guard obsStudioState != nil else { return }
        let pass = obsWsPassword
        let port = obsWsPort
        for slot in slots where !previewManager.runningSlotIds.contains(slot.id) {
            if let data = try? await ObsWebSocketClient.fetchSourceScreenshot(sourceName: slot.obsInputName, imageWidth: 420, wsPort: port, password: pass),
               let img = NSImage(data: data) {
                previewManager.updateObsFrame(slotId: slot.id, image: img)
            }
        }
    }

    func testObsConnection(saveOnSuccess: Bool) async {
        obsTestInProgress = true
        obsConnectionState = .connecting
        obsLastError = nil
        obsStatusMessage = isArabic ? "جاري اختبار الاتصال بـ OBS على المنفذ \(obsWsPort)…" : "Testing OBS WebSocket on port \(obsWsPort)…"
        defer { obsTestInProgress = false }

        do {
            let diag = try await ObsWebSocketClient.testConnection(wsPort: obsWsPort, password: obsWsPassword)
            if saveOnSuccess {
                let ok = KeychainStore.saveObsPassword(obsWsPassword)
                passwordSavedInKeychain = ok && !obsWsPassword.isEmpty
            }
            obsConnectionState = .connected
            obsLastConnectedAt = Date()
            obsLastError = nil
            obsDiagnosticDetail = "OBS \(diag.obsVersion) • WS v\(diag.obsWebSocketVersion) • \(diag.sceneCount) scenes, \(diag.inputCount) inputs"
            obsStatusMessage = saveOnSuccess
                ? (isArabic ? "نجحت المصادقة مع OBS \(diag.obsVersion) وتم حفظ كلمة المرور في Keychain" : "Authenticated OBS \(diag.obsVersion) and saved to Keychain")
                : (isArabic ? "الاتصال والمصادقة ناجحان مع OBS \(diag.obsVersion)" : "OBS \(diag.obsVersion) connection & auth verified")
            logEvent(category: "OBS", message: "Verified OBS \(diag.obsVersion) WS v\(diag.obsWebSocketVersion) (\(diag.sceneCount) scenes)")
            await runDiagnostics()
        } catch {
            obsStudioState = nil
            if let wsErr = error as? ObsWebSocketError, wsErr.isAuthIssue {
                obsConnectionState = .authError
            } else {
                obsConnectionState = .disconnected
            }
            recordObsError(error)
        }
    }

    func runDiagnostics() async {
        recomputeConflicts()
        firewallSummary = FirewallChecker.readGlobalFirewallSummary()
        udpPortAvailable = PortChecker.isUdpPortBindable(selectedSlot?.srtPort ?? srtPort)
        virtualCameraStatus = VirtualCameraExtensionInspector.inspectStatus()
        systemPerf = SystemPerformanceMonitor.capture()

        let tracked = slots.map(\.obsInputName)
        obsConnectionState = .connecting
        do {
            let state = try await ObsWebSocketClient.fetchStudioState(trackedInputs: tracked, wsPort: obsWsPort, password: obsWsPassword)
            obsStudioState = state
            obsConnectionState = .connected
            obsLastConnectedAt = Date()
            obsLastError = nil
            obsDiagnosticDetail = "OBS \(state.snapshot.obsVersion) • WS v\(state.obsWebSocketVersion) • Port \(obsWsPort)"
            obsStatusMessage = "OBS \(state.snapshot.obsVersion) Connected"
            for slot in slots {
                if let v = try? await ObsWebSocketClient.verifyCameraSource(sceneName: slot.obsSceneName, inputName: slot.obsInputName, wsPort: obsWsPort, password: obsWsPassword) {
                    applyVerification(v, forSlotId: slot.id)
                }
            }
            syncLifecycleStates()
        } catch {
            obsStudioState = nil
            if let wsErr = error as? ObsWebSocketError, wsErr.isAuthIssue {
                obsConnectionState = .authError
            } else {
                obsConnectionState = .disconnected
            }
            obsDiagnosticDetail = error.localizedDescription
            recordObsError(error)
        }
    }

    func exportDiagnosticsReport() {
        let report = DiagnosticsExporter.formatReport(
            slots: slots,
            conflicts: conflicts,
            obsConnected: obsStudioState != nil,
            obsVersion: obsStudioState?.snapshot.obsVersion ?? "-",
            virtualCamStatus: virtualCameraStatus.label(arabic: false),
            udpActive: discoveryActive,
            firewallSummary: firewallSummary,
            perf: systemPerf,
            events: eventLog
        )
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "obs4kcam-diagnostics.txt"
        if panel.runModal() == .OK, let url = panel.url {
            try? report.write(to: url, atomically: true, encoding: .utf8)
            logEvent(category: "DIAG", message: "Exported diagnostics → \(url.lastPathComponent)")
        }
    }

    func refreshInterfaces() {
        let found = MacNetworkHelper.activeIPv4Interfaces()
        interfaces = found
        if selectedIp.isEmpty || !found.contains(where: { $0.ip == selectedIp }) {
            selectedIp = found.first?.ip ?? ""
        }
    }

    func savePasswordToKeychain() {
        Task { await testObsConnection(saveOnSuccess: true) }
    }

    func clearPasswordFromKeychain() {
        obsWsPassword = ""
        _ = KeychainStore.deleteObsPassword()
        passwordSavedInKeychain = false
        obsStatusMessage = isArabic ? "تم مسح كلمة المرور من Keychain" : "Password cleared from Keychain"
        Task { await pollObsSilently() }
    }

    private func recordObsError(_ error: Error) {
        obsLastError = error.localizedDescription
        obsStatusMessage = error.localizedDescription
        logEvent(category: "OBS", message: error.localizedDescription, isError: true)
    }

    func logEvent(category: String, message: String, isError: Bool = false) {
        eventLog.insert(StudioEvent(category: category, message: message, isError: isError), at: 0)
        if eventLog.count > 200 {
            eventLog.removeLast(eventLog.count - 200)
        }
    }

    func clearEventLog() { eventLog.removeAll() }

    func copyEventLog() {
        let text = eventLog.map { "[\($0.category)] \($0.message)" }.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

struct ContentView: View {
    @StateObject private var vm = StudioViewModel()

    private var colorSchemeOverride: ColorScheme? {
        switch vm.themeMode {
        case .dark: return .dark
        case .light: return .light
        case .system: return nil
        }
    }

    var body: some View {
        NavigationSplitView {
            List(StudioSection.allCases, selection: Binding<StudioSection?>(
                get: { vm.selectedSection },
                set: { if let sec = $0 { vm.selectedSection = sec } }
            )) { section in
                Label(section.title(arabic: vm.isArabic), systemImage: section.symbolName)
                    .tag(section)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 190, ideal: 215, max: 250)
        } detail: {
            VStack(spacing: 0) {
                TopBroadcastStatusBar(vm: vm)

                Group {
                    switch vm.selectedSection {
                    case .dashboard:
                        DashboardWorkspaceView(vm: vm)
                    case .cameras:
                        CamerasManagementView(vm: vm)
                    case .studio:
                        ProductionStudioView(vm: vm, previewManager: vm.previewManager)
                    case .obsControl:
                        ObsControlWorkspaceView(vm: vm)
                    case .audioMixer:
                        AudioMixerWorkspaceView(vm: vm)
                    case .networkMonitor:
                        NetworkMonitorWorkspaceView(vm: vm)
                    case .recordings:
                        RecordingsWorkspaceView(vm: vm)
                    case .diagnostics:
                        DiagnosticsWorkspaceView(vm: vm)
                    case .settings:
                        SettingsWorkspaceView(vm: vm)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 1120, minHeight: 740)
        .preferredColorScheme(colorSchemeOverride)
        .environment(\.layoutDirection, vm.isArabic ? .rightToLeft : .leftToRight)
        .sheet(isPresented: $vm.showAddCameraSheet) {
            AddCameraQrSheet(vm: vm)
        }
        .task {
            await vm.runDiagnostics()
        }
    }
}

@main
struct ObsCamMacApp: App {
    var body: some Scene {
        WindowGroup("OBS 4K Cam v4.0 Studio") {
            ContentView()
        }
    }
}
