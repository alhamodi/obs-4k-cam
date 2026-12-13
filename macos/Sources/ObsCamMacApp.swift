import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI

enum MacTab: String, CaseIterable, Identifiable {
    case connect
    case diagnostics
    case events
    case guide
    var id: String { rawValue }
}

enum MacThemeMode: String, CaseIterable, Identifiable {
    case dark
    case light
    case system
    var id: String { rawValue }
}

private final class ObsTallyCache: @unchecked Sendable {
    private let lock = NSLock()
    private var snapshot: ObsStatusSnapshot?

    func update(_ snapshot: ObsStatusSnapshot?) {
        lock.lock()
        self.snapshot = snapshot
        lock.unlock()
    }

    func tallyReply(for device: ConnectedDevice) -> (TallyState, Bool, Bool) {
        lock.lock()
        let snap = self.snapshot
        lock.unlock()
        guard let snap else { return (.none, false, false) }
        return (snap.tally(forSourceName: device.obsInputName), snap.isStreaming, snap.isRecording)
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

    @Published var selectedTab: MacTab = .connect
    @Published var interfaces: [MacNetworkInterface] = []
    @Published var selectedIp: String = ""
    @Published var obsWsPassword: String = ""
    @Published var passwordSavedInKeychain: Bool = false
    @Published var discoveryActive: Bool = false
    @Published var discoveryBindError: String? = nil
    @Published var lastClientPing: String = "بانتظار بحث الجوال…"
    @Published var obsStatusMessage: String = ""
    @Published var isUpdatingObs: Bool = false
    @Published var obsSnapshot: ObsStatusSnapshot? = nil {
        didSet {
            tallyCache.update(obsSnapshot)
            refreshDeviceTallies()
        }
    }
    @Published var firewallSummary: String = ""
    @Published var udpPortAvailable: Bool = true

    // Live Multi-Camera Control Center state (populated ONLY from real UDP heartbeats)
    @Published var connectedDevices: [ConnectedDevice] = []
    @Published var eventLog: [StudioEvent] = []
    @Published var previewImage: NSImage? = nil
    @Published var selectedPreviewSource: String = ObsWebSocketClient.defaultInputName
    @Published var isLoadingPreview: Bool = false

    private let responder = UdpDiscoveryResponder()
    private let tallyCache = ObsTallyCache()
    private var timer: Timer?
    private var terminateObserver: NSObjectProtocol?
    private var obsPollCounter = 0

    var themeMode: MacThemeMode {
        get { MacThemeMode(rawValue: themeModeRaw) ?? .dark }
        set { themeModeRaw = newValue.rawValue }
    }

    init() {
        let savedPass = KeychainStore.loadObsPassword()
        obsWsPassword = savedPass
        passwordSavedInKeychain = !savedPass.isEmpty

        refreshInterfaces()
        responder.srtPort = srtPort
        responder.tallyProvider = { [tallyCache] device in
            tallyCache.tallyReply(for: device)
        }
        responder.onBindStatus = { [weak self] active, err in
            Task { @MainActor in
                self?.discoveryActive = active
                self?.discoveryBindError = err
                self?.logEvent(
                    category: "DISCOVERY",
                    message: active ? "UDP 9001 Discovery & Heartbeat active" : "UDP 9001 bind failed: \(err ?? "-")",
                    isError: !active
                )
            }
        }
        responder.onClientPing = { [weak self] senderIp in
            Task { @MainActor in
                let formatter = DateFormatter()
                formatter.dateFormat = "HH:mm:ss"
                self?.lastClientPing = "\(senderIp) @ \(formatter.string(from: Date()))"
                self?.logEvent(category: "DISCOVERY", message: "Discover ping from \(senderIp)")
            }
        }
        responder.onDeviceHeartbeat = { [weak self] device in
            Task { @MainActor in
                self?.handleHeartbeat(device)
            }
        }
        responder.start()

        timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.pruneExpiredDevices()
                self.obsPollCounter += 1
                if self.obsPollCounter % 2 == 0 {
                    self.refreshInterfaces()
                    await self.pollObsSilently()
                }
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
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        let text = eventLog.map {
            "[\(formatter.string(from: $0.timestamp))] [\($0.category)] \($0.message)"
        }.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func handleHeartbeat(_ device: ConnectedDevice) {
        let existingIdx = connectedDevices.firstIndex(where: { $0.id == device.id })
        let updatedTally = obsSnapshot?.tally(forSourceName: device.obsInputName) ?? device.tally
        var stamped = device
        stamped.tally = updatedTally

        if let idx = existingIdx {
            let prev = connectedDevices[idx]
            if prev.state != stamped.state {
                logEvent(category: "DEVICE", message: "\(stamped.name) (\(stamped.platform)) → \(stamped.state) on port \(stamped.srtPort)")
            }
            if prev.tally != stamped.tally {
                logEvent(category: "TALLY", message: "\(stamped.name) tally → \(stamped.tally.rawValue)")
            }
            connectedDevices[idx] = stamped
        } else {
            connectedDevices.append(stamped)
            logEvent(category: "DEVICE", message: "Connected: \(stamped.name) (\(stamped.platform), \(stamped.ip):\(stamped.srtPort))")
        }
    }

    private func pruneExpiredDevices() {
        let active = MultiCamPortAllocator.pruneStaleDevices(connectedDevices, timeoutSeconds: 10.0)
        if active.count != connectedDevices.count {
            let activeIds = Set(active.map(\.id))
            for removed in connectedDevices where !activeIds.contains(removed.id) {
                logEvent(category: "DEVICE", message: "Disconnected (timeout): \(removed.name) (\(removed.ip))", isError: true)
            }
            connectedDevices = active
        }
    }

    private func refreshDeviceTallies() {
        guard let obs = obsSnapshot else { return }
        for idx in connectedDevices.indices {
            connectedDevices[idx].tally = obs.tally(forSourceName: connectedDevices[idx].obsInputName)
        }
    }

    func refreshInterfaces() {
        let found = MacNetworkHelper.activeIPv4Interfaces()
        interfaces = found
        if selectedIp.isEmpty || !found.contains(where: { $0.ip == selectedIp }) {
            selectedIp = found.first?.ip ?? ""
        }
    }

    var obsListenerUrl: String {
        SrtUrlBuilder.listenerUrl(port: srtPort, latencyMs: latencyMs)
    }

    var phoneSrtUrl: String {
        SrtUrlBuilder.callerUrl(hostIp: selectedIp, port: srtPort)
    }

    var overallTallyState: TallyState {
        if let obs = obsSnapshot {
            if let prog = connectedDevices.first(where: { $0.tally == .program }) {
                return prog.tally
            }
            let primaryTally = obs.tally(forSourceName: ObsWebSocketClient.defaultInputName)
            if primaryTally != .none { return primaryTally }
            if let prev = connectedDevices.first(where: { $0.tally == .preview }) {
                return prev.tally
            }
        }
        return .none
    }

    func applyPreset(_ preset: MacObsPreset) {
        srtPort = preset.port
        latencyMs = preset.latencyMs
    }

    func allocateNextMultiCamPort() {
        var used = Set(connectedDevices.map(\.srtPort))
        used.insert(srtPort)
        let next = MultiCamPortAllocator.nextAvailablePort(basePort: 9000, usedPorts: used)
        srtPort = next
        logEvent(category: "DEVICE", message: "Allocated multi-cam SRT port \(next)")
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

    func configureObsSource(inputName: String = ObsWebSocketClient.defaultInputName, portOverride: Int? = nil) {
        isUpdatingObs = true
        obsStatusMessage = isArabic ? "جاري الاتصال بـ OBS…" : "Connecting to OBS…"
        let port = portOverride ?? srtPort
        let latency = latencyMs
        let pass = obsWsPassword
        Task {
            do {
                let message = try await ObsWebSocketClient.upsertSrtSource(
                    inputName: inputName,
                    srtPort: port,
                    latencyMs: latency,
                    password: pass
                )
                self.obsStatusMessage = message
                self.selectedPreviewSource = inputName
                self.logEvent(category: "OBS", message: message)
                await self.runDiagnostics()
                await self.refreshSourcePreview(sourceName: inputName)
            } catch {
                self.obsStatusMessage = error.localizedDescription
                self.logEvent(category: "OBS", message: error.localizedDescription, isError: true)
            }
            self.isUpdatingObs = false
        }
    }

    func refreshSourcePreview(sourceName: String? = nil) async {
        let target = sourceName ?? selectedPreviewSource
        selectedPreviewSource = target
        isLoadingPreview = true
        defer { isLoadingPreview = false }
        do {
            if let data = try await ObsWebSocketClient.fetchSourceScreenshot(sourceName: target, imageWidth: 480, password: obsWsPassword),
               let img = NSImage(data: data) {
                previewImage = img
                logEvent(category: "OBS", message: "Updated source preview for \"\(target)\"")
            }
        } catch {
            previewImage = nil
            logEvent(category: "OBS", message: "Preview unavailable for \"\(target)\": \(error.localizedDescription)", isError: true)
        }
    }

    func toggleObsStream() {
        guard let obs = obsSnapshot else { return }
        let target = !obs.isStreaming
        Task {
            do {
                try await ObsWebSocketClient.setStreamActive(target, password: obsWsPassword)
                logEvent(category: "OBS", message: target ? "Started OBS Stream" : "Stopped OBS Stream")
                await pollObsSilently()
            } catch {
                obsStatusMessage = error.localizedDescription
                logEvent(category: "OBS", message: error.localizedDescription, isError: true)
            }
        }
    }

    func toggleObsRecord() {
        guard let obs = obsSnapshot else { return }
        let target = !obs.isRecording
        Task {
            do {
                try await ObsWebSocketClient.setRecordActive(target, password: obsWsPassword)
                logEvent(category: "OBS", message: target ? "Started OBS Recording" : "Stopped OBS Recording")
                await pollObsSilently()
            } catch {
                obsStatusMessage = error.localizedDescription
                logEvent(category: "OBS", message: error.localizedDescription, isError: true)
            }
        }
    }

    private func pollObsSilently() async {
        do {
            obsSnapshot = try await ObsWebSocketClient.fetchStatus(password: obsWsPassword)
        } catch {
            obsSnapshot = nil
        }
    }

    func runDiagnostics() async {
        firewallSummary = FirewallChecker.readGlobalFirewallSummary()
        udpPortAvailable = PortChecker.isUdpPortBindable(srtPort)
        do {
            let snap = try await ObsWebSocketClient.fetchStatus(password: obsWsPassword)
            obsSnapshot = snap
            obsStatusMessage = isArabic ? "اتصال OBS WebSocket سليم (v\(snap.obsVersion))" : "OBS WebSocket connected (v\(snap.obsVersion))"
            logEvent(category: "DIAG", message: "Diagnostics passed — OBS \(snap.obsVersion), Scene: \(snap.activeScene)")
        } catch {
            obsSnapshot = nil
            obsStatusMessage = error.localizedDescription
            logEvent(category: "DIAG", message: error.localizedDescription, isError: true)
        }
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
        VStack(alignment: .leading, spacing: 14) {
            headerBar
            studioStatusStrip

            Picker("", selection: $vm.selectedTab) {
                Text(vm.isArabic ? "الاستوديو وOBS" : "Studio & OBS").tag(MacTab.connect)
                Text(vm.isArabic ? "التشخيص" : "Diagnostics").tag(MacTab.diagnostics)
                Text(vm.isArabic ? "سجل الأحداث (\(vm.eventLog.count))" : "Events (\(vm.eventLog.count))").tag(MacTab.events)
                Text(vm.isArabic ? "دليل الإعداد" : "Setup Guide").tag(MacTab.guide)
            }
            .pickerStyle(.segmented)

            switch vm.selectedTab {
            case .connect:
                connectView
            case .diagnostics:
                diagnosticsView
            case .events:
                eventsView
            case .guide:
                guideView
            }
        }
        .padding(18)
        .frame(width: 720)
        .preferredColorScheme(colorSchemeOverride)
        .environment(\.layoutDirection, vm.isArabic ? .rightToLeft : .leftToRight)
        .task {
            await vm.runDiagnostics()
        }
    }

    private var headerBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text("OBS 4K Cam v2.0.0 — \(vm.isArabic ? "مركز تحكم البث" : "Broadcast Control Center")")
                    .font(.title3.bold())
                Text(vm.discoveryActive
                     ? (vm.isArabic ? "البحث والنبض التلقائي نشط على UDP 9001 (بدون إنترنت)" : "Auto-Discovery & Heartbeat active on UDP 9001 (offline LAN/Hotspot)")
                     : (vm.isArabic ? "تنبيه: تعذر ربط UDP 9001 (\(vm.discoveryBindError ?? "-"))" : "UDP 9001 error: \(vm.discoveryBindError ?? "-")"))
                    .font(.caption)
                    .foregroundStyle(vm.discoveryActive ? Color.secondary : Color.orange)
            }

            Spacer()

            Picker("", selection: $vm.themeModeRaw) {
                Text("Dark").tag(MacThemeMode.dark.rawValue)
                Text("Light").tag(MacThemeMode.light.rawValue)
            }
            .pickerStyle(.segmented)
            .frame(width: 110)

            Button(vm.isArabic ? "EN" : "عربي") {
                vm.isArabic.toggle()
            }
            .buttonStyle(.bordered)
        }
    }

    private var studioStatusStrip: some View {
        HStack(spacing: 10) {
            tallyBadge(vm.overallTallyState)

            if let obs = vm.obsSnapshot {
                Label("OBS \(obs.obsVersion) • \(obs.activeScene)", systemImage: "checkmark.circle.fill")
                    .font(.caption.bold())
                    .foregroundStyle(.green)

                Spacer()

                Button(obs.isStreaming
                       ? (vm.isArabic ? "إيقاف البث" : "Stop Stream")
                       : (vm.isArabic ? "بدء البث" : "Start Stream")) {
                    vm.toggleObsStream()
                }
                .buttonStyle(.borderedProminent)
                .tint(obs.isStreaming ? .red : .accentColor)
                .controlSize(.small)

                Button(obs.isRecording
                       ? (vm.isArabic ? "إيقاف التسجيل" : "Stop Rec")
                       : (vm.isArabic ? "تسجيل" : "Record")) {
                    vm.toggleObsRecord()
                }
                .buttonStyle(.bordered)
                .tint(obs.isRecording ? .orange : .primary)
                .controlSize(.small)
            } else {
                Label(vm.isArabic ? "OBS WebSocket غير متصل (4455)" : "OBS WebSocket Offline (4455)", systemImage: "xmark.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(vm.isArabic ? "اتصال بـ OBS" : "Connect OBS") {
                    Task { await vm.runDiagnostics() }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(10)
        .background(Color.black.opacity(0.18))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private var connectView: some View {
        VStack(alignment: .leading, spacing: 12) {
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
                    }

                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(vm.isArabic ? "منفذ SRT" : "SRT Port")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            HStack(spacing: 4) {
                                TextField("9000", value: $vm.srtPort, format: .number)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 80)
                                Button(vm.isArabic ? "+كاميرا" : "+Cam") {
                                    vm.allocateNextMultiCamPort()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .help(vm.isArabic ? "تخصيص المنفذ التالي لإضافة هاتف آخر" : "Allocate next SRT port for an additional camera")
                            }
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text(vm.isArabic ? "التأخير" : "Latency")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Picker("", selection: $vm.latencyMs) {
                                Text("50 ms").tag(50)
                                Text("120 ms").tag(120)
                                Text("250 ms").tag(250)
                                Text("500 ms").tag(500)
                            }
                            .labelsHidden()
                            .frame(width: 105)
                        }
                    }

                    HStack(spacing: 6) {
                        ForEach(MacObsPreset.all) { preset in
                            Button(preset.id.uppercased()) {
                                vm.applyPreset(preset)
                            }
                            .buttonStyle(.bordered)
                            .font(.caption)
                        }
                    }

                    Text("\(vm.isArabic ? "آخر اتصال من الجوال:" : "Last phone ping:") \(vm.lastClientPing)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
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

            Divider()

            HStack(alignment: .top, spacing: 12) {
                connectedDevicesPanel
                sourcePreviewPanel
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text(vm.isArabic ? "تكامل OBS Studio التلقائي (\(ObsWebSocketClient.defaultInputName))" : "OBS Studio Auto-Setup (\(ObsWebSocketClient.defaultInputName))")
                    .font(.subheadline.bold())

                HStack(spacing: 8) {
                    SecureField(vm.isArabic ? "كلمة مرور OBS WebSocket (اختياري)" : "OBS WebSocket Password (optional)", text: $vm.obsWsPassword)
                        .textFieldStyle(.roundedBorder)

                    Button(vm.isArabic ? "حفظ Keychain" : "Save") {
                        vm.savePasswordToKeychain()
                    }
                    .buttonStyle(.bordered)

                    if vm.passwordSavedInKeychain {
                        Button(vm.isArabic ? "مسح" : "Clear") {
                            vm.clearPasswordFromKeychain()
                        }
                        .buttonStyle(.bordered)
                    }

                    Button {
                        vm.configureObsSource()
                    } label: {
                        Text(vm.isUpdatingObs ? (vm.isArabic ? "جاري التحديث…" : "Updating…") : (vm.isArabic ? "إضافة / تحديث في OBS" : "Add / Update OBS"))
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(vm.isUpdatingObs)
                }

                HStack {
                    Text(vm.obsListenerUrl)
                        .font(.system(size: 11, design: .monospaced))
                        .padding(6)
                        .background(Color.black.opacity(0.18))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .textSelection(.enabled)

                    Button(vm.isArabic ? "نسخ رابط OBS" : "Copy OBS URL") {
                        vm.copyListenerUrl()
                    }
                }

                if !vm.obsStatusMessage.isEmpty {
                    Text(vm.obsStatusMessage)
                        .font(.caption)
                        .foregroundStyle(.primary)
                }
            }
        }
    }

    private var connectedDevicesPanel: some View {
        GroupBox(vm.isArabic ? "الأجهزة المتصلة فعلياً (\(vm.connectedDevices.count))" : "Live Connected Devices (\(vm.connectedDevices.count))") {
            VStack(alignment: .leading, spacing: 8) {
                if vm.connectedDevices.isEmpty {
                    Text(vm.isArabic
                         ? "لا توجد أجهزة متصلة فعلياً بعد.\nافتح OBS 4K Cam على الهاتف واضغط بحث أو بدء البث."
                         : "No real devices connected yet.\nOpen OBS 4K Cam on your phone to register via heartbeat.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 110, alignment: .center)
                        .multilineTextAlignment(.center)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(vm.connectedDevices) { dev in
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Circle()
                                            .fill(qualityColor(dev.quality))
                                            .frame(width: 8, height: 8)
                                        Text("\(dev.name) (\(dev.platform))")
                                            .font(.caption.bold())
                                        Spacer()
                                        tallyBadge(dev.tally)
                                        Text(dev.state)
                                            .font(.system(size: 10, weight: .bold))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(dev.state == "LIVE" ? Color.red.opacity(0.85) : Color.gray.opacity(0.35))
                                            .foregroundStyle(.white)
                                            .clipShape(Capsule())
                                    }

                                    Text("\(dev.ip):\(dev.srtPort) • \(dev.resolution)@\(dev.fps) • \(String(format: "%.1f", dev.mbps)) Mbps • RTT \(dev.rttMs)ms • Bat \(dev.batteryPct)%")
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(.secondary)

                                    HStack(spacing: 6) {
                                        Button(vm.isArabic ? "ربط بـ OBS" : "Upsert OBS") {
                                            vm.configureObsSource(inputName: dev.obsInputName, portOverride: dev.srtPort)
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)

                                        Button(vm.isArabic ? "معاينة" : "Preview") {
                                            Task { await vm.refreshSourcePreview(sourceName: dev.obsInputName) }
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                        .disabled(vm.obsSnapshot == nil)
                                    }
                                }
                                .padding(8)
                                .background(Color.black.opacity(0.15))
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                        }
                    }
                    .frame(height: 120)
                }
            }
            .padding(6)
        }
        .frame(maxWidth: .infinity)
    }

    private var sourcePreviewPanel: some View {
        GroupBox(vm.isArabic ? "معاينة مصدر OBS" : "OBS Source Preview") {
            VStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.black.opacity(0.45))
                        .frame(width: 220, height: 112)

                    if let img = vm.previewImage {
                        Image(nsImage: img)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 216, height: 108)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    } else {
                        Text(vm.obsSnapshot == nil
                             ? (vm.isArabic ? "OBS غير متصل" : "OBS Offline")
                             : (vm.isArabic ? "اضغط تحديث لجلب إطار من OBS" : "Click Refresh for OBS frame"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(8)
                    }
                }

                HStack {
                    Text(vm.selectedPreviewSource)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Button(vm.isLoadingPreview ? "…" : (vm.isArabic ? "تحديث" : "Refresh")) {
                        Task { await vm.refreshSourcePreview() }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(vm.obsSnapshot == nil || vm.isLoadingPreview)
                }
            }
            .padding(6)
        }
        .frame(width: 250)
    }

    private var diagnosticsView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(vm.isArabic ? "فحص النظام والشبكة الفعلي" : "Live System & Network Diagnostics")
                    .font(.headline)
                Spacer()
                Button(vm.isArabic ? "إعادة الفحص" : "Re-check") {
                    Task { await vm.runDiagnostics() }
                }
                .buttonStyle(.bordered)
            }

            GroupBox {
                VStack(alignment: .leading, spacing: 6) {
                    diagRow(vm.isArabic ? "منفذ الاكتشاف UDP 9001" : "Discovery UDP 9001", vm.discoveryActive ? "Active" : "Blocked/In Use")
                    diagRow(vm.isArabic ? "توفر منفذ SRT \(vm.srtPort)" : "SRT UDP Port \(vm.srtPort)", vm.udpPortAvailable ? "Available (or shared)" : "Busy (OBS Listening / Another App)")
                    diagRow(vm.isArabic ? "جدار حماية macOS" : "macOS Firewall", vm.firewallSummary.isEmpty ? "-" : vm.firewallSummary)
                    if let obs = vm.obsSnapshot {
                        diagRow("OBS Studio", "Connected (v\(obs.obsVersion))")
                        diagRow(vm.isArabic ? "مشهد البث (Program)" : "Program Scene", obs.activeScene)
                        diagRow(vm.isArabic ? "مشهد المعاينة (Preview)" : "Preview Scene", obs.previewScene ?? "Studio Mode Off")
                        diagRow(vm.isArabic ? "حالة البث / التسجيل" : "Stream / Record", "\(obs.isStreaming ? "LIVE" : "Off") / \(obs.isRecording ? "REC" : "Off")")
                        diagRow(ObsWebSocketClient.defaultInputName, obs.srtSourceConfigured ? "Configured" : "Not Added Yet")
                    } else {
                        diagRow("OBS WebSocket (4455)", vm.isArabic ? "غير متصل — شغّل OBS وفعّل WebSocket" : "Not connected — open OBS & enable WebSocket")
                    }
                }
                .padding(6)
            }

            if !vm.obsStatusMessage.isEmpty {
                Text(vm.obsStatusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var eventsView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(vm.isArabic ? "سجل الأحداث المباشر" : "Live Studio Event Log")
                    .font(.headline)
                Spacer()
                Button(vm.isArabic ? "نسخ السجل" : "Copy") {
                    vm.copyEventLog()
                }
                .buttonStyle(.bordered)
                Button(vm.isArabic ? "مسح" : "Clear") {
                    vm.clearEventLog()
                }
                .buttonStyle(.bordered)
            }

            GroupBox {
                if vm.eventLog.isEmpty {
                    Text(vm.isArabic ? "لا توجد أحداث مسجلة بعد." : "No events logged yet.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 220, alignment: .center)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(vm.eventLog) { item in
                                HStack(alignment: .top, spacing: 8) {
                                    Text(formatEventTime(item.timestamp))
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                    Text("[\(item.category)]")
                                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                                        .foregroundStyle(item.isError ? Color.red : Color.accentColor)
                                    Text(item.message)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(item.isError ? Color.orange : Color.primary)
                                }
                            }
                        }
                        .padding(6)
                    }
                    .frame(height: 240)
                }
            }
        }
    }

    private var guideView: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(vm.isArabic ? "خطوات التشغيل خلال 30 ثانية بدون إنترنت (والتصوير بأكثر من كاميرا):" : "30-Second Offline & Multi-Cam Setup:")
                .font(.headline)
            Text(vm.isArabic
                 ? "1. شغّل هوتسبوت من الآيفون أو الأندرويد على تردد 5 GHz (بدون الحاجة لبيانات/إنترنت) واربط الماك به.\n2. افتح OBS Studio وتأكد من تفعيل Tools ← WebSocket Server Settings (منفذ 4455).\n3. عند تشغيل التطبيق على الهاتف، سيظهر تلقائياً في قائمة (الأجهزة المتصلة فعلياً) مع جودة الشبكة ومؤشر Tally (أحمر عند ظهوره على البث Program، وأخضر في المعاينة Preview).\n4. لإضافة هاتف ثانٍ: اضغط (+كاميرا) لتخصيص منفذ 9002، أو اضغط (ربط بـ OBS) من بطاقة الهاتف مباشرة."
                 : "1. Enable 5 GHz Hotspot on your phone (no internet required) and connect this Mac.\n2. Open OBS Studio and enable Tools → WebSocket Server Settings (port 4455).\n3. Launch OBS 4K Cam on each phone — it registers in Live Connected Devices and receives real OBS Tally (Red=PROGRAM, Green=PREVIEW).\n4. For a second camera, tap +Cam for port 9002 and click Upsert OBS on the device card.")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func tallyBadge(_ tally: TallyState) -> some View {
        let color: Color = switch tally {
        case .program: .red
        case .preview: .green
        case .none: .gray.opacity(0.4)
        }
        let text: String = switch tally {
        case .program: "ON AIR"
        case .preview: "PREVIEW"
        case .none: "IDLE"
        }
        return Text(text)
            .font(.system(size: 10, weight: .bold))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(color)
            .foregroundStyle(.white)
            .clipShape(Capsule())
    }

    private func qualityColor(_ quality: String) -> Color {
        switch quality.uppercased() {
        case "EXCELLENT": return .green
        case "GOOD": return .mint
        case "FAIR": return .orange
        case "POOR": return .red
        default: return .gray
        }
    }

    private func formatEventTime(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f.string(from: date)
    }

    private func diagRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.system(size: 12, design: .monospaced))
        }
    }

    private func makeQrImage(text: String) -> NSImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 6, y: 6))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: 112, height: 112))
    }
}

@main
struct ObsCamMacApp: App {
    var body: some Scene {
        WindowGroup("OBS 4K Cam") {
            ContentView()
        }
        .windowResizability(.contentSize)
    }
}
