import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI

enum MacTab: String, CaseIterable, Identifiable {
    case connect
    case diagnostics
    case guide
    var id: String { rawValue }
}

enum MacThemeMode: String, CaseIterable, Identifiable {
    case dark
    case light
    case system
    var id: String { rawValue }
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
    @Published var obsSnapshot: ObsStatusSnapshot? = nil
    @Published var firewallSummary: String = ""
    @Published var udpPortAvailable: Bool = true

    private let responder = UdpDiscoveryResponder()
    private var timer: Timer?
    private var terminateObserver: NSObjectProtocol?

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
        responder.onBindStatus = { [weak self] active, err in
            Task { @MainActor in
                self?.discoveryActive = active
                self?.discoveryBindError = err
            }
        }
        responder.onClientPing = { [weak self] senderIp in
            Task { @MainActor in
                let formatter = DateFormatter()
                formatter.dateFormat = "HH:mm:ss"
                self?.lastClientPing = "\(senderIp) @ \(formatter.string(from: Date()))"
            }
        }
        responder.start()

        timer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshInterfaces()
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

    func applyPreset(_ preset: MacObsPreset) {
        srtPort = preset.port
        latencyMs = preset.latencyMs
    }

    func savePasswordToKeychain() {
        let ok = KeychainStore.saveObsPassword(obsWsPassword)
        passwordSavedInKeychain = ok && !obsWsPassword.isEmpty
        obsStatusMessage = ok
            ? (isArabic ? "تم حفظ كلمة المرور في Keychain بأمان" : "Password saved securely in Keychain")
            : (isArabic ? "تعذر الحفظ في Keychain" : "Keychain save failed")
    }

    func clearPasswordFromKeychain() {
        obsWsPassword = ""
        _ = KeychainStore.deleteObsPassword()
        passwordSavedInKeychain = false
        obsStatusMessage = isArabic ? "تم حذف كلمة المرور من Keychain" : "Password removed from Keychain"
    }

    func copyListenerUrl() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(obsListenerUrl, forType: .string)
        obsStatusMessage = isArabic ? "تم نسخ رابط OBS إلى الحافظة" : "OBS Listener URL copied"
    }

    func configureObsSource() {
        isUpdatingObs = true
        obsStatusMessage = isArabic ? "جاري الاتصال بـ OBS…" : "Connecting to OBS…"
        let port = srtPort
        let latency = latencyMs
        let pass = obsWsPassword
        Task {
            do {
                let message = try await ObsWebSocketClient.upsertSrtSource(
                    srtPort: port,
                    latencyMs: latency,
                    password: pass
                )
                self.obsStatusMessage = message
                await self.runDiagnostics()
            } catch {
                self.obsStatusMessage = error.localizedDescription
            }
            self.isUpdatingObs = false
        }
    }

    func runDiagnostics() async {
        firewallSummary = FirewallChecker.readGlobalFirewallSummary()
        udpPortAvailable = PortChecker.isUdpPortBindable(srtPort)
        do {
            obsSnapshot = try await ObsWebSocketClient.fetchStatus(password: obsWsPassword)
            obsStatusMessage = isArabic ? "اتصال OBS WebSocket سليم" : "OBS WebSocket connected"
        } catch {
            obsSnapshot = nil
            obsStatusMessage = error.localizedDescription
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

            Picker("", selection: $vm.selectedTab) {
                Text(vm.isArabic ? "الاتصال وOBS" : "Studio & OBS").tag(MacTab.connect)
                Text(vm.isArabic ? "التشخيص" : "Diagnostics").tag(MacTab.diagnostics)
                Text(vm.isArabic ? "دليل الإعداد" : "Setup Guide").tag(MacTab.guide)
            }
            .pickerStyle(.segmented)

            switch vm.selectedTab {
            case .connect:
                connectView
            case .diagnostics:
                diagnosticsView
            case .guide:
                guideView
            }
        }
        .padding(18)
        .frame(width: 600)
        .preferredColorScheme(colorSchemeOverride)
        .environment(\.layoutDirection, vm.isArabic ? .rightToLeft : .leftToRight)
        .task {
            await vm.runDiagnostics()
        }
    }

    private var headerBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text("OBS 4K Cam v2.0.0 — \(vm.isArabic ? "مستقبل الماك" : "Mac Receiver")")
                    .font(.title3.bold())
                Text(vm.discoveryActive
                     ? (vm.isArabic ? "البحث التلقائي نشط على UDP 9001 (بدون إنترنت)" : "Auto-Discovery active on UDP 9001 (offline LAN/Hotspot)")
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
                            TextField("9000", value: $vm.srtPort, format: .number)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 90)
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
                            .frame(width: 116, height: 116)
                            .background(Color.white)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        Text(vm.phoneSrtUrl)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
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
                        diagRow(vm.isArabic ? "المشهد النشط" : "Active Scene", obs.activeScene)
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

    private func diagRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.system(size: 12, design: .monospaced))
        }
    }

    private var guideView: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(vm.isArabic ? "خطوات التشغيل خلال 30 ثانية بدون إنترنت:" : "30-Second Offline Setup:")
                .font(.headline)
            Text(vm.isArabic
                 ? "1. شغّل هوتسبوت من الآيفون أو الأندرويد على تردد 5 GHz (بدون الحاجة لبيانات/إنترنت) واربط الماك به.\n2. افتح OBS Studio وتأكد من تفعيل Tools → WebSocket Server Settings (منفذ 4455).\n3. اضغط زر (إضافة / تحديث في OBS) في هذا التطبيق.\n4. افتح تطبيق OBS 4K Cam على الجوال واضغط بحث ثم بدء البث."
                 : "1. Enable 5 GHz Hotspot on your phone (no internet required) and connect this Mac.\n2. Open OBS Studio and enable Tools → WebSocket Server Settings (port 4455).\n3. Click (Add / Update OBS) in this companion app.\n4. Open OBS 4K Cam on your phone, tap Discover, then GO LIVE.")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func makeQrImage(text: String) -> NSImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 6, y: 6))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: 116, height: 116))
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
