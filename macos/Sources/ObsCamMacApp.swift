import AppKit
import SwiftUI

enum MacTab: String, CaseIterable, Identifiable {
    case cameras
    case audio
    case setup
    case diagnostics
    case events
    var id: String { rawValue }
}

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
final class MacCompanionViewModel: ObservableObject {
    @AppStorage("mac_srt_port") var srtPort: Int = 9000 {
        didSet { responder.srtPort = srtPort }
    }
    @AppStorage("mac_latency_ms") var latencyMs: Int = 50
    @AppStorage("mac_theme_mode") var themeModeRaw: String = MacThemeMode.dark.rawValue
    @AppStorage("mac_lang_ar") var isArabic: Bool = true

    @Published var selectedTab: MacTab = .cameras
    @Published var wallLayout: VideoWallLayout = .grid2x2
    @Published var slots: [CameraSlot] = CameraRegistryEngine.defaultSlots(count: 4)
    @Published var selectedSlotId: String = "cam-1"
    @Published var conflicts: [SlotConflict] = []

    @Published var interfaces: [MacNetworkInterface] = []
    @Published var selectedIp: String = ""
    @Published var obsWsPassword: String = ""
    @Published var passwordSavedInKeychain: Bool = false
    @Published var discoveryActive: Bool = false
    @Published var discoveryBindError: String? = nil
    @Published var lastClientPing: String = "بانتظار بحث الجوال…"
    @Published var obsStatusMessage: String = ""
    @Published var lastObsError: String? = nil
    @Published var isUpdatingObs: Bool = false
    @Published var studioState: ObsStudioState? = nil {
        didSet {
            syncBridgeAndSlotTallies()
        }
    }
    @Published var selectedTransitionName: String = "Cut"
    @Published var transitionDurationMs: Int = 300
    @Published var firewallSummary: String = ""
    @Published var udpPortAvailable: Bool = true
    @Published var eventLog: [StudioEvent] = []

    let previewManager = SrtVideoPreviewManager()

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

    var connectedSlotsCount: Int {
        slots.filter(\.isConnected).count
    }

    var obsSnapshot: ObsStatusSnapshot? {
        studioState?.snapshot
    }

    init() {
        let savedPass = KeychainStore.loadObsPassword()
        obsWsPassword = savedPass
        passwordSavedInKeychain = !savedPass.isEmpty

        refreshInterfaces()
        recomputeConflicts()
        bridge.update(studioState: nil, slots: slots)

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
                    message: active ? "UDP 9001 Studio Hub active" : "UDP 9001 bind error: \(err ?? "-")",
                    isError: !active
                )
            }
        }
        responder.onClientPing = { [weak self] senderIp in
            Task { @MainActor in
                let f = DateFormatter()
                f.dateFormat = "HH:mm:ss"
                self?.lastClientPing = "\(senderIp) @ \(f.string(from: Date()))"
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
                if self.tickCount % 2 == 0 {
                    self.refreshInterfaces()
                    await self.pollObsSilently()
                }
                await self.refreshObsVideoWallFrames()
            }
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
    }

    // MARK: - Slots & Conflicts

    func addCameraSlot() {
        slots = CameraRegistryEngine.addSlot(to: slots, latencyMs: latencyMs)
        recomputeConflicts()
        logEvent(category: "STUDIO", message: "Added CAM \(slots.count) (SRT :\(slots.last?.srtPort ?? 9000))")
    }

    func removeLastCameraSlot() {
        if let last = slots.last {
            previewManager.stopReceiver(slotId: last.id)
        }
        slots = CameraRegistryEngine.removeLastEmptyOrExcessSlot(from: slots)
        if !slots.contains(where: { $0.id == selectedSlotId }), let first = slots.first {
            selectedSlotId = first.id
        }
        recomputeConflicts()
    }

    func syncResponderPortIfSlot1() {
        if let first = slots.first {
            srtPort = first.srtPort
        }
        recomputeConflicts()
    }

    func recomputeConflicts() {
        conflicts = CameraRegistryValidator.detectConflicts(slots: slots)
    }

    func applyPreviewMode(forSlotAt index: Int) {
        guard slots.indices.contains(index) else { return }
        let slot = slots[index]
        switch slot.previewMode {
        case .directSrt:
            previewManager.startReceiver(slotId: slot.id, port: slot.srtPort, latencyMs: slot.latencyMs)
            logEvent(category: "VIDEO", message: "Started DirectSRT HW preview on :\(slot.srtPort) for \(slot.customName)")
        case .obsLiveFrame:
            previewManager.stopReceiver(slotId: slot.id)
            logEvent(category: "VIDEO", message: "Switched \(slot.customName) preview to OBS Live Frame")
        }
    }

    // MARK: - Heartbeat Ingestion

    private func handleHeartbeat(_ device: ConnectedDevice) {
        let prevSlots = slots
        guard let idx = CameraRegistryEngine.ingestHeartbeat(device, into: &slots) else { return }
        let isNew = prevSlots.count != slots.count || prevSlots[idx].device == nil
        if isNew {
            logEvent(category: "DEVICE", message: "Online CAM \(slots[idx].slotNumber): \(device.name) (\(device.platform) \(device.ip):\(device.srtPort))")
        }
        if slots[idx].audio.dropoutDetected && (prevSlots.indices.contains(idx) ? !prevSlots[idx].audio.dropoutDetected : false) {
            logEvent(category: "AUDIO", message: "Audio dropout detected on CAM \(slots[idx].slotNumber) (\(slots[idx].customName))", isError: true)
        }
        recomputeConflicts()
        syncBridgeAndSlotTallies()
    }

    private func pruneExpiredDevices() {
        let expired = CameraRegistryEngine.expireStaleDevices(in: &slots, timeoutSeconds: 10.0)
        if !expired.isEmpty {
            for dev in expired {
                logEvent(category: "DEVICE", message: "Offline (timeout): \(dev.name) (\(dev.ip))", isError: true)
            }
            syncBridgeAndSlotTallies()
        }
    }

    private func syncBridgeAndSlotTallies() {
        bridge.update(studioState: studioState, slots: slots)
        for idx in slots.indices {
            if let obs = studioState?.snapshot {
                slots[idx].tally = obs.tally(forSourceName: slots[idx].obsInputName)
            } else {
                slots[idx].tally = .none
            }
            if let obsAudio = studioState?.audioInputs[slots[idx].obsInputName] {
                slots[idx].audio.volumeDb = obsAudio.volumeDb
                slots[idx].audio.isMuted = obsAudio.isMuted
                slots[idx].audio.syncOffsetMs = obsAudio.syncOffsetMs
            }
        }
    }

    // MARK: - Remote Camera Operator

    func sendRemoteCommand(to slot: CameraSlot, payload: String) {
        guard let devId = slot.assignedDeviceId, !devId.isEmpty else { return }
        let cmd = commandQueue.enqueue(deviceId: devId, payload: payload)
        logEvent(category: "OPERATOR", message: "Queued #\(cmd.id) → CAM \(slot.slotNumber): \(payload)")
    }

    // MARK: - OBS Studio Director

    var overallTallyState: TallyState {
        if slots.contains(where: { $0.tally == .program }) { return .program }
        if slots.contains(where: { $0.tally == .preview }) { return .preview }
        if let snap = studioState?.snapshot {
            return snap.tally(forSourceName: ObsWebSocketClient.defaultInputName)
        }
        return .none
    }

    func setObsStudioMode(_ enabled: Bool) {
        let pass = obsWsPassword
        Task {
            do {
                try await ObsWebSocketClient.setStudioModeEnabled(enabled, password: pass)
                logEvent(category: "OBS", message: "Studio Mode → \(enabled ? "ON" : "OFF")")
                await pollObsSilently()
            } catch {
                recordObsError(error)
            }
        }
    }

    func provisionAllCameraScenes() {
        let pass = obsWsPassword
        let currentSlots = slots
        isUpdatingObs = true
        Task {
            do {
                try await ObsWebSocketClient.setStudioModeEnabled(true, password: pass)
                for slot in currentSlots {
                    _ = try await ObsWebSocketClient.upsertSrtSource(
                        inputName: slot.obsInputName,
                        srtPort: slot.srtPort,
                        latencyMs: slot.latencyMs,
                        password: pass,
                        sceneName: slot.obsSceneName
                    )
                }
                logEvent(category: "OBS", message: "Provisioned \(currentSlots.count) OBS Studio scenes & SRT inputs")
                obsStatusMessage = isArabic ? "تم إنشاء وتحديث مشاهد \(currentSlots.count) كاميرات في OBS" : "Provisioned \(currentSlots.count) camera scenes in OBS"
                await pollObsSilently()
            } catch {
                recordObsError(error)
            }
            isUpdatingObs = false
        }
    }

    func sendSlotToPreview(_ slot: CameraSlot) {
        selectedSlotId = slot.id
        let pass = obsWsPassword
        let targetScene = slot.obsSceneName
        let sceneExists = studioState?.scenes.contains(targetScene) ?? false
        guard sceneExists else {
            lastObsError = isArabic ? "مشهد \(targetScene) غير موجود — اضغط تجهيز مشاهد OBS أولاً" : "Scene \(targetScene) not found — click Provision OBS Scenes"
            logEvent(category: "SWITCHER", message: lastObsError ?? "", isError: true)
            return
        }
        Task {
            do {
                if studioState?.studioModeEnabled == true {
                    try await ObsWebSocketClient.setPreviewScene(targetScene, password: pass)
                    logEvent(category: "SWITCHER", message: "Preview → \(targetScene)")
                } else {
                    try await ObsWebSocketClient.setProgramScene(targetScene, password: pass)
                    logEvent(category: "SWITCHER", message: "Program → \(targetScene)")
                }
                await pollObsSilently()
            } catch {
                recordObsError(error)
            }
        }
    }

    func cutToSlot(_ slot: CameraSlot) {
        selectedSlotId = slot.id
        let pass = obsWsPassword
        let targetScene = slot.obsSceneName
        Task {
            do {
                try await ObsWebSocketClient.setProgramScene(targetScene, password: pass)
                logEvent(category: "SWITCHER", message: "CUT → \(targetScene)")
                await pollObsSilently()
            } catch {
                recordObsError(error)
            }
        }
    }

    func performCut() {
        let previewScene = studioState?.snapshot.previewScene ?? selectedSlot?.obsSceneName
        let pass = obsWsPassword
        Task {
            do {
                try await ObsWebSocketClient.triggerCut(toScene: previewScene, password: pass)
                logEvent(category: "SWITCHER", message: "CUT executed → \(previewScene ?? "-")")
                await pollObsSilently()
            } catch {
                recordObsError(error)
            }
        }
    }

    func performTransition() {
        let pass = obsWsPassword
        let tName = selectedTransitionName
        let dur = transitionDurationMs
        Task {
            do {
                try await ObsWebSocketClient.triggerTransition(transitionName: tName, durationMs: dur, password: pass)
                logEvent(category: "SWITCHER", message: "TRANSITION (\(tName) \(dur)ms)")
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
        Task {
            do {
                try await ObsWebSocketClient.setInputVolumeDb(inputName: name, db: db, password: pass)
                logEvent(category: "AUDIO", message: "\(name) gain → \(String(format: "%.1f", db)) dB")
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
        Task {
            do {
                try await ObsWebSocketClient.setInputMute(inputName: name, muted: nextMute, password: pass)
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
        Task {
            do {
                try await ObsWebSocketClient.setInputAudioSyncOffset(inputName: name, offsetMs: offset, password: pass)
                logEvent(category: "AUDIO", message: "\(name) sync offset → \(offset)ms")
            } catch {
                recordObsError(error)
            }
        }
    }

    // MARK: - Live Video Wall Polling (OBS Screenshots)

    private func refreshObsVideoWallFrames() async {
        guard studioState != nil else { return }
        let pass = obsWsPassword
        for slot in slots where slot.previewMode == .obsLiveFrame {
            if let data = try? await ObsWebSocketClient.fetchSourceScreenshot(sourceName: slot.obsInputName, imageWidth: 420, password: pass),
               let img = NSImage(data: data) {
                previewManager.updateObsFrame(slotId: slot.id, image: img)
            }
        }
    }

    // MARK: - Network, Keychain, Legacy Setup

    func refreshInterfaces() {
        let found = MacNetworkHelper.activeIPv4Interfaces()
        interfaces = found
        if selectedIp.isEmpty || !found.contains(where: { $0.ip == selectedIp }) {
            selectedIp = found.first?.ip ?? ""
        }
    }

    var obsListenerUrl: String {
        let port = selectedSlot?.srtPort ?? srtPort
        return SrtUrlBuilder.listenerUrl(port: port, latencyMs: latencyMs)
    }

    var phoneSrtUrl: String {
        let port = selectedSlot?.srtPort ?? srtPort
        return SrtUrlBuilder.callerUrl(hostIp: selectedIp, port: port)
    }

    func applyPreset(_ preset: MacObsPreset) {
        srtPort = preset.port
        latencyMs = preset.latencyMs
        if !slots.isEmpty {
            slots[0].srtPort = preset.port
            slots[0].latencyMs = preset.latencyMs
        }
        recomputeConflicts()
    }

    func savePasswordToKeychain() {
        let ok = KeychainStore.saveObsPassword(obsWsPassword)
        passwordSavedInKeychain = ok && !obsWsPassword.isEmpty
        obsStatusMessage = ok
            ? (isArabic ? "تم حفظ كلمة المرور في Keychain بأمان" : "Password saved securely in Keychain")
            : (isArabic ? "تعذر الحفظ في Keychain" : "Keychain save failed")
        logEvent(category: "OBS", message: obsStatusMessage, isError: !ok)
    }

    func clearPasswordFromKeychain() {
        obsWsPassword = ""
        _ = KeychainStore.deleteObsPassword()
        passwordSavedInKeychain = false
        obsStatusMessage = isArabic ? "تم حذف كلمة المرور من Keychain" : "Password removed from Keychain"
        logEvent(category: "OBS", message: obsStatusMessage)
    }

    func copyListenerUrl() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(obsListenerUrl, forType: .string)
        obsStatusMessage = isArabic ? "تم نسخ رابط OBS إلى الحافظة" : "OBS Listener URL copied"
    }

    func configureObsSource(slot: CameraSlot? = nil) {
        let target = slot ?? selectedSlot
        let inputName = target?.obsInputName ?? ObsWebSocketClient.defaultInputName
        let port = target?.srtPort ?? srtPort
        let latency = target?.latencyMs ?? latencyMs
        let pass = obsWsPassword

        isUpdatingObs = true
        obsStatusMessage = isArabic ? "جاري الاتصال بـ OBS…" : "Connecting to OBS…"
        Task {
            do {
                let message = try await ObsWebSocketClient.upsertSrtSource(
                    inputName: inputName,
                    srtPort: port,
                    latencyMs: latency,
                    password: pass
                )
                obsStatusMessage = message
                lastObsError = nil
                logEvent(category: "OBS", message: message)
                await runDiagnostics()
            } catch {
                recordObsError(error)
            }
            isUpdatingObs = false
        }
    }

    func toggleObsStream() {
        guard let state = studioState else { return }
        let target = !state.snapshot.isStreaming
        let pass = obsWsPassword
        Task {
            do {
                try await ObsWebSocketClient.setStreamActive(target, password: pass)
                logEvent(category: "OBS", message: target ? "Started OBS Stream" : "Stopped OBS Stream")
                await pollObsSilently()
            } catch {
                recordObsError(error)
            }
        }
    }

    func toggleObsRecord() {
        guard let state = studioState else { return }
        let target = !state.snapshot.isRecording
        let pass = obsWsPassword
        Task {
            do {
                try await ObsWebSocketClient.setRecordActive(target, password: pass)
                logEvent(category: "OBS", message: target ? "Started OBS Recording" : "Stopped OBS Recording")
                await pollObsSilently()
            } catch {
                recordObsError(error)
            }
        }
    }

    private func pollObsSilently() async {
        let tracked = slots.map(\.obsInputName)
        do {
            let state = try await ObsWebSocketClient.fetchStudioState(trackedInputs: tracked, password: obsWsPassword)
            studioState = state
            lastObsError = nil
            if let firstTrans = state.transitions.first, !state.transitions.contains(selectedTransitionName) {
                selectedTransitionName = firstTrans
            }
        } catch {
            studioState = nil
        }
    }

    func runDiagnostics() async {
        recomputeConflicts()
        firewallSummary = FirewallChecker.readGlobalFirewallSummary()
        udpPortAvailable = PortChecker.isUdpPortBindable(selectedSlot?.srtPort ?? srtPort)
        let tracked = slots.map(\.obsInputName)
        do {
            let state = try await ObsWebSocketClient.fetchStudioState(trackedInputs: tracked, password: obsWsPassword)
            studioState = state
            lastObsError = nil
            obsStatusMessage = isArabic ? "اتصال OBS WebSocket سليم (v\(state.snapshot.obsVersion))" : "OBS WebSocket connected (v\(state.snapshot.obsVersion))"
            logEvent(category: "DIAG", message: "Diagnostics passed — OBS \(state.snapshot.obsVersion), Program: \(state.snapshot.activeScene)")
        } catch {
            studioState = nil
            recordObsError(error)
        }
    }

    private func recordObsError(_ error: Error) {
        let msg = error.localizedDescription
        lastObsError = msg
        obsStatusMessage = msg
        logEvent(category: "OBS", message: msg, isError: true)
    }

    func logEvent(category: String, message: String, isError: Bool = false) {
        let entry = StudioEvent(category: category, message: message, isError: isError)
        eventLog.insert(entry, at: 0)
        if eventLog.count > 200 {
            eventLog.removeLast(eventLog.count - 200)
        }
    }

    func clearEventLog() {
        eventLog.removeAll()
    }

    func copyEventLog() {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        let text = eventLog.map { "[\(f.string(from: $0.timestamp))] [\($0.category)] \($0.message)" }.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

struct ContentView: View {
    @StateObject private var vm = MacCompanionViewModel()

    private var colorSchemeOverride: ColorScheme? {
        switch vm.themeMode {
        case .dark: return .dark
        case .light: return .light
        case .system: return nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            StudioHeaderBar(vm: vm)
            ObsBroadcastStrip(vm: vm)

            VideoWallView(vm: vm, previewManager: vm.previewManager)
            ProductionSwitcherBar(vm: vm)

            Picker("", selection: $vm.selectedTab) {
                Text(vm.isArabic ? "الكاميرات والرسوم" : "Cameras & Charts").tag(MacTab.cameras)
                Text(vm.isArabic ? "خلاط الصوت" : "Audio Mixer").tag(MacTab.audio)
                Text(vm.isArabic ? "الربط وQR" : "Network & OBS Setup").tag(MacTab.setup)
                Text(vm.isArabic ? "التشخيص" : "Diagnostics").tag(MacTab.diagnostics)
                Text(vm.isArabic ? "سجل الأحداث (\(vm.eventLog.count))" : "Events (\(vm.eventLog.count))").tag(MacTab.events)
            }
            .pickerStyle(.segmented)

            Group {
                switch vm.selectedTab {
                case .cameras:
                    CameraManagerDockView(vm: vm)
                case .audio:
                    AudioMixerView(vm: vm)
                case .setup:
                    setupView
                case .diagnostics:
                    diagnosticsView
                case .events:
                    eventsView
                }
            }
            .frame(minHeight: 225)
        }
        .padding(16)
        .frame(minWidth: 1060, minHeight: 780)
        .preferredColorScheme(colorSchemeOverride)
        .environment(\.layoutDirection, vm.isArabic ? .rightToLeft : .leftToRight)
        .task {
            await vm.runDiagnostics()
        }
    }

    private var setupView: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                Text(vm.isArabic ? "عنوان IP الماك على الهوتسبوت / الشبكة" : "Mac Local / Hotspot IP")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if vm.interfaces.isEmpty {
                    Text(vm.isArabic ? "غير متصل بشبكة واي فاي أو هوتسبوت" : "No active Wi-Fi or Hotspot interface")
                        .foregroundStyle(.orange)
                } else {
                    Picker("", selection: $vm.selectedIp) {
                        ForEach(vm.interfaces) { iface in
                            Text("\(iface.ip)  (\(iface.name))").tag(iface.ip)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 260)
                }

                HStack(spacing: 8) {
                    SecureField(vm.isArabic ? "كلمة مرور OBS WebSocket (اختياري)" : "OBS WebSocket Password (optional)", text: $vm.obsWsPassword)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 240)

                    Button(vm.isArabic ? "حفظ Keychain" : "Save Keychain") {
                        vm.savePasswordToKeychain()
                    }
                    .buttonStyle(.bordered)

                    if vm.passwordSavedInKeychain {
                        Button(vm.isArabic ? "مسح" : "Clear") {
                            vm.clearPasswordFromKeychain()
                        }
                        .buttonStyle(.bordered)
                    }
                }

                HStack(spacing: 8) {
                    Text(vm.obsListenerUrl)
                        .font(.system(size: 11, design: .monospaced))
                        .padding(6)
                        .background(Color.black.opacity(0.18))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .textSelection(.enabled)

                    Button(vm.isArabic ? "نسخ رابط OBS" : "Copy OBS URL") {
                        vm.copyListenerUrl()
                    }

                    Button(vm.isArabic ? "إضافة / تحديث في OBS" : "Upsert Selected in OBS") {
                        vm.configureObsSource()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(vm.isUpdatingObs)
                }

                if !vm.obsStatusMessage.isEmpty {
                    Text(vm.obsStatusMessage)
                        .font(.caption)
                }
            }

            Spacer()

            if let qr = makeQrImage(text: vm.phoneSrtUrl) {
                VStack(spacing: 4) {
                    Image(nsImage: qr)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 112, height: 112)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    Text(vm.phoneSrtUrl)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(10)
    }

    private var diagnosticsView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(vm.isArabic ? "فحص الاستوديو والمنافذ الفعلي" : "Live Studio & Port Diagnostics")
                    .font(.headline)
                Spacer()
                Button(vm.isArabic ? "إعادة الفحص" : "Re-check") {
                    Task { await vm.runDiagnostics() }
                }
                .buttonStyle(.bordered)
            }

            GroupBox {
                VStack(alignment: .leading, spacing: 6) {
                    diagRow(vm.isArabic ? "منفذ الاكتشاف والنبض UDP 9001" : "Studio Hub UDP 9001", vm.discoveryActive ? "Active" : "Blocked/In Use")
                    diagRow(vm.isArabic ? "تعارضات المنافذ والأجهزة" : "Slot Port/Device Conflicts", vm.conflicts.isEmpty ? "None" : "\(vm.conflicts.count) Conflict(s)")
                    diagRow(vm.isArabic ? "جدار حماية macOS" : "macOS Firewall", vm.firewallSummary.isEmpty ? "-" : vm.firewallSummary)
                    if let state = vm.studioState {
                        diagRow("OBS Studio", "Connected (v\(state.snapshot.obsVersion))")
                        diagRow("Program / Preview", "\(state.snapshot.activeScene) / \(state.snapshot.previewScene ?? "Off")")
                        diagRow("Scenes / Transitions", "\(state.scenes.count) scenes / \(state.transitions.count) transitions")
                    } else {
                        diagRow("OBS WebSocket (4455)", vm.lastObsError ?? "Disconnected")
                    }
                }
                .padding(6)
            }

            ForEach(vm.conflicts) { conflict in
                Text("⚠ \(conflict.message)")
                    .font(.caption.bold())
                    .foregroundStyle(.red)
            }
        }
    }

    private var eventsView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(vm.isArabic ? "سجل أحداث الاستوديو" : "Studio Event Log")
                    .font(.headline)
                Spacer()
                Button(vm.isArabic ? "نسخ" : "Copy") { vm.copyEventLog() }.buttonStyle(.bordered)
                Button(vm.isArabic ? "مسح" : "Clear") { vm.clearEventLog() }.buttonStyle(.bordered)
            }
            GroupBox {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(vm.eventLog) { item in
                            HStack(spacing: 8) {
                                Text("[\(item.category)]")
                                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                                    .foregroundStyle(item.isError ? .red : .cyan)
                                Text(item.message)
                                    .font(.system(size: 11, design: .monospaced))
                            }
                        }
                    }
                    .padding(6)
                }
                .frame(height: 165)
            }
        }
    }

    private func diagRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.system(size: 12, design: .monospaced))
        }
    }
}

@main
struct ObsCamMacApp: App {
    var body: some Scene {
        WindowGroup("OBS 4K Cam v3.0 Studio") {
            ContentView()
        }
    }
}
