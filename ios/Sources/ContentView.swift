import AVFoundation
import HaishinKit
import SwiftUI

struct CameraPreviewRepresentable: UIViewRepresentable {
    let view: MTHKView

    func makeUIView(context: Context) -> MTHKView {
        view.videoGravity = .resizeAspect
        view.backgroundColor = .black
        return view
    }

    func updateUIView(_ uiView: MTHKView, context: Context) {
        uiView.videoGravity = .resizeAspect
    }
}

struct ContentView: View {
    @StateObject private var manager = StreamManager()
    @State private var showSettings = false
    @State private var showProCamera = false
    @State private var showHistory = false
    @State private var showHelp = false
    @State private var showQrScanner = false
    @State private var showImportAlert = false
    @State private var importJsonText = ""
    @State private var isDimmed = false
    @State private var savedBrightness: CGFloat = UIScreen.main.brightness
    @State private var baseZoomFactor: CGFloat = 1.0

    private var colorSchemeOverride: ColorScheme? {
        switch manager.themePreference {
        case .dark: return .dark
        case .light: return .light
        case .system: return nil
        }
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.ignoresSafeArea()

                CameraPreviewRepresentable(view: manager.previewView)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { location in
                        let nx = min(max(location.x / max(geo.size.width, 1), 0), 1)
                        let ny = min(max(location.y / max(geo.size.height, 1), 0), 1)
                        manager.tapToFocus(normalizedPoint: CGPoint(x: nx, y: ny))
                    }
                    .gesture(
                        MagnificationGesture()
                            .onChanged { value in
                                manager.applyZoom(baseZoomFactor * value)
                            }
                            .onEnded { _ in
                                baseZoomFactor = manager.zoomFactor
                            }
                    )

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        statusPill
                        Spacer()
                    }
                    if let permAlert = manager.permissionAlertText {
                        alertBanner(text: permAlert, showSettingsButton: true)
                    } else if let thermal = manager.thermalWarningText {
                        alertBanner(text: thermal, showSettingsButton: false)
                    }
                    Spacer()
                }
                .padding(16)

                HStack {
                    Spacer()
                    controlRail
                }
                .padding(.trailing, 16)

                if showProCamera {
                    proCameraOverlay
                }

                if showSettings {
                    settingsOverlay
                }

                if isDimmed {
                    dimmerOverlay
                }

                if manager.tallyState == "PROGRAM" || manager.tallyState == "PREVIEW" {
                    RoundedRectangle(cornerRadius: 4)
                        .strokeBorder(manager.tallyState == "PROGRAM" ? Color.red : Color.green, lineWidth: manager.tallyState == "PROGRAM" ? 5 : 4)
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                }
            }
        }
        .statusBarHidden(true)
        .preferredColorScheme(colorSchemeOverride)
        .environment(\.layoutDirection, manager.isArabic ? .rightToLeft : .leftToRight)
        .task {
            UIApplication.shared.isIdleTimerDisabled = true
            await manager.setupCamera()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
            Task { await manager.updateVideoOrientationOnRotate() }
        }
        .sheet(isPresented: $showHistory) {
            historySheet
        }
        .sheet(isPresented: $showHelp) {
            helpSheet
        }
        .sheet(isPresented: $showQrScanner) {
            QrScannerView(isArabic: manager.isArabic) { scanned in
                if !manager.applyPairingUrl(scanned) {
                    manager.statusMessage = manager.isArabic ? "رمز QR غير صالح لهذا الاستوديو" : "Invalid OBS 4K Cam QR code"
                    manager.isError = true
                }
            }
        }
        .onOpenURL { url in
            _ = manager.applyPairingUrl(url.absoluteString)
        }
        .alert(manager.isArabic ? "استيراد ملفات JSON" : "Import Profiles JSON", isPresented: $showImportAlert) {
            TextField("JSON", text: $importJsonText)
            Button(manager.isArabic ? "استيراد" : "Import") {
                _ = manager.importProfilesJson(importJsonText)
            }
            Button(manager.isArabic ? "إلغاء" : "Cancel", role: .cancel) {}
        }
    }

    private var statusPill: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 10, height: 10)
                Text(manager.quality.label(arabic: manager.isArabic))
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(qualityColor)
                if manager.tallyState == "PROGRAM" || manager.tallyState == "PREVIEW" {
                    Text(manager.tallyState == "PROGRAM" ? "ON AIR" : "PREVIEW")
                        .font(.system(size: 10, weight: .black))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(manager.tallyState == "PROGRAM" ? Color.red : Color.green, in: Capsule())
                        .foregroundStyle(.white)
                }
                Text(manager.statusMessage)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if manager.isStreaming {
                    Text(manager.durationText)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.white)
                }
            }
            Text(manager.statsLine)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.white.opacity(0.75))
            Text("\(manager.telemetryLine) • Bat:\(manager.batteryPercent)%")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.white.opacity(0.65))
            if let opNotice = manager.lastRemoteCommandNotice {
                Text("\(manager.cameraOperatorName) • \(opNotice)")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.cyan)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 18))
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .stroke(.white.opacity(0.18), lineWidth: 1)
        )
    }

    private func alertBanner(text: String, showSettingsButton: Bool) -> some View {
        HStack(spacing: 8) {
            Text(text)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.yellow)
            if showSettingsButton {
                Button(manager.isArabic ? "فتح الإعدادات" : "Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.cyan)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 14))
    }

    private var statusColor: Color {
        if manager.isStreaming { return .red }
        if manager.isConnecting { return .orange }
        if manager.isError { return .red }
        return .gray
    }

    private var qualityColor: Color {
        switch manager.quality {
        case .excellent: return .green
        case .good: return .blue
        case .fair: return .orange
        case .poor: return .red
        case .offline: return .gray
        }
    }

    private var controlRail: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 10) {
                circleIconButton("qrcode.viewfinder") {
                    showQrScanner = true
                }

                circleIconButton("magnifyingglass") {
                    Task { await manager.discoverObs(autoStart: false) }
                }

                circleIconButton("camera.rotate") {
                    Task { await manager.switchCamera() }
                }

                Button {
                    Task { await manager.toggleStreaming() }
                } label: {
                    Text(manager.isStreaming || manager.isConnecting ? (manager.isArabic ? "إيقاف" : "STOP") : (manager.isArabic ? "بدء" : "LIVE"))
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 66, height: 66)
                        .background(manager.isStreaming || manager.isConnecting ? Color.red : Color.green, in: Circle())
                        .overlay(Circle().stroke(.white, lineWidth: 3))
                }

                circleIconButton("slider.horizontal.3") {
                    showProCamera = true
                }

                if manager.activeProfile.audioEnabled {
                    circleIconButton(manager.isAudioMuted ? "mic.slash.fill" : "mic.fill") {
                        Task { await manager.toggleMute() }
                    }
                }

                if manager.capabilities.supportsTorch && !manager.isFrontCamera {
                    circleIconButton(manager.isTorchOn ? "bolt.fill" : "bolt") {
                        Task { await manager.toggleTorch() }
                    }
                }

                circleIconButton("moon.fill") {
                    savedBrightness = UIScreen.main.brightness
                    UIScreen.main.brightness = 0.01
                    isDimmed = true
                }

                circleIconButton("gearshape.fill") {
                    showSettings = true
                }
            }
            .padding(.vertical, 10)
        }
    }

    private func circleIconButton(_ systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 42, height: 42)
                .background(.black.opacity(0.68), in: Circle())
                .overlay(Circle().stroke(.white.opacity(0.18), lineWidth: 1))
        }
    }

    private var proCameraOverlay: some View {
        ZStack {
            Color.black.opacity(0.55)
                .ignoresSafeArea()
                .onTapGesture { showProCamera = false }

            VStack(alignment: .leading, spacing: 12) {
                Text(manager.isArabic ? "تحكم الكاميرا الاحترافي" : "Pro Camera Controls")
                    .font(.headline)

                VStack(alignment: .leading, spacing: 4) {
                    Text(String(format: "%@ (%.1fx)", manager.isArabic ? "التكبير" : "Zoom", manager.zoomFactor))
                        .font(.caption)
                    Slider(
                        value: Binding(
                            get: { Double(manager.zoomFactor) },
                            set: { manager.applyZoom(CGFloat($0)) }
                        ),
                        in: 1.0...Double(max(manager.capabilities.maxZoom, 1.1))
                    )
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(String(format: "%@ (%.1f EV)", manager.isArabic ? "التعريض" : "Exposure", manager.exposureBias))
                            .font(.caption)
                        Spacer()
                        Toggle("AE Lock", isOn: Binding(
                            get: { manager.isExposureLocked },
                            set: { manager.applyExposure(bias: manager.exposureBias, locked: $0) }
                        ))
                        .labelsHidden()
                        Text("AE Lock").font(.caption)
                    }
                    Slider(
                        value: Binding(
                            get: { manager.exposureBias },
                            set: { manager.applyExposure(bias: $0, locked: manager.isExposureLocked) }
                        ),
                        in: manager.capabilities.minExposureBias...manager.capabilities.maxExposureBias
                    )
                }

                Toggle(manager.isArabic ? "قفل توازن اللون الأبيض (AWB Lock)" : "White Balance Lock", isOn: Binding(
                    get: { manager.isWhiteBalanceLocked },
                    set: { manager.setWhiteBalanceLocked($0) }
                ))

                Toggle(manager.isArabic ? "قفل التركيز (Focus Lock)" : "Focus Lock", isOn: Binding(
                    get: { manager.isFocusLocked },
                    set: { manager.setFocusLocked($0) }
                ))

                Toggle(manager.isArabic ? "تثبيت الصورة" : "Video Stabilization", isOn: $manager.activeProfile.stabilizationEnabled)

                HStack {
                    Spacer()
                    Button(manager.isArabic ? "إغلاق" : "Done") {
                        manager.saveActiveProfileChanges()
                        showProCamera = false
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(18)
            .frame(maxWidth: 420)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        }
    }

    private var settingsOverlay: some View {
        ZStack {
            Color.black.opacity(0.6)
                .ignoresSafeArea()
                .onTapGesture {
                    manager.stopMicTest()
                    showSettings = false
                }

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(manager.isArabic ? "إعدادات البث والملفات (SRT)" : "Stream & Profiles (SRT)")
                            .font(.headline)
                        Spacer()
                        Button(manager.isArabic ? "السجل" : "History") { showHistory = true }
                        Button(manager.isArabic ? "دليل OBS" : "Guide") { showHelp = true }
                    }

                    HStack {
                        Picker("Profile", selection: Binding(
                            get: { manager.activeProfile.id },
                            set: { id in
                                if let p = manager.profiles.first(where: { $0.id == id }) {
                                    manager.selectProfile(p)
                                }
                            }
                        )) {
                            ForEach(manager.profiles) { p in
                                Text(p.name).tag(p.id)
                            }
                        }
                        Button("+") { manager.createNewProfile() }
                        Button("×") { manager.deleteActiveProfile() }
                            .foregroundStyle(.red)
                    }

                    TextField(manager.isArabic ? "اسم الملف" : "Profile Name", text: $manager.activeProfile.name)
                        .textFieldStyle(.roundedBorder)

                    Picker("SRT Mode", selection: $manager.activeProfile.srtMode) {
                        ForEach(SrtConnectionMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)

                    HStack(spacing: 8) {
                        if manager.activeProfile.srtMode == .caller {
                            TextField(manager.isArabic ? "IP الماك" : "Mac IP", text: $manager.activeProfile.hostIp)
                                .textFieldStyle(.roundedBorder)
                                .keyboardType(.decimalPad)
                        }
                        TextField("Port", value: $manager.activeProfile.port, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .keyboardType(.numberPad)
                            .frame(width: 90)
                    }

                    SecureField(manager.isArabic ? "كلمة مرور SRT (10-79 حرفاً اختياري)" : "Optional SRT Passphrase (10-79 chars)", text: $manager.passphraseInput)
                        .textFieldStyle(.roundedBorder)

                    HStack {
                        Button(manager.isArabic ? "اختبار الاتصال" : "Test Connection") {
                            Task { await manager.runDiagnostics() }
                        }
                        .buttonStyle(.bordered)

                        Button(manager.isTestingMic ? (manager.isArabic ? "إيقاف المايك" : "Stop Mic") : (manager.isArabic ? "اختبار المايك" : "Test Mic")) {
                            manager.toggleMicTest()
                        }
                        .buttonStyle(.bordered)
                    }

                    if manager.isTestingMic {
                        ProgressView(value: Double(manager.micLevelPercent), total: 100.0)
                        Text("Mic: \(manager.micLevelDb) dBFS (\(manager.micLevelPercent)%)")
                            .font(.caption.monospaced())
                    }

                    if !manager.diagnosticText.isEmpty {
                        Text(manager.diagnosticText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if let capWarn = manager.capabilityWarning {
                        Text(capWarn)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }

                    pickerRow(manager.isArabic ? "الدقة" : "Resolution") {
                        Picker("", selection: $manager.activeProfile.resolution) {
                            ForEach(StreamResolution.allCases) { res in
                                let supported = manager.capabilities.supportedResolutions.contains(res)
                                Text(supported ? res.rawValue : "\(res.rawValue) (N/A)").tag(res)
                            }
                        }
                        .pickerStyle(.segmented)
                    }

                    pickerRow(manager.isArabic ? "الإطارات" : "FPS") {
                        let allowedFps = manager.capabilities.supportedFps(for: manager.activeProfile.resolution)
                        Picker("", selection: $manager.activeProfile.fps) {
                            ForEach([24, 30, 60], id: \.self) { rate in
                                let ok = allowedFps.isEmpty || allowedFps.contains(rate)
                                Text(ok ? "\(rate) fps" : "\(rate) (N/A)").tag(rate)
                            }
                        }
                        .pickerStyle(.segmented)
                    }

                    pickerRow(manager.isArabic ? "الترميز" : "Codec") {
                        Picker("", selection: $manager.activeProfile.codec) {
                            ForEach(StreamCodecOption.allCases) { c in
                                Text(c.displayName).tag(c)
                            }
                        }
                        .pickerStyle(.segmented)
                    }

                    pickerRow("Bitrate (Mbps)") {
                        Picker("", selection: $manager.activeProfile.bitrateMbps) {
                            Text("4M").tag(4)
                            Text("8M").tag(8)
                            Text("12M").tag(12)
                            Text("16M").tag(16)
                            Text("24M").tag(24)
                        }
                        .pickerStyle(.segmented)
                    }

                    pickerRow("SRT Latency") {
                        Picker("", selection: $manager.activeProfile.latencyMs) {
                            Text("50 ms").tag(50)
                            Text("120 ms").tag(120)
                            Text("250 ms").tag(250)
                            Text("500 ms").tag(500)
                        }
                        .pickerStyle(.segmented)
                    }

                    Toggle(manager.isArabic ? "بث الصوت مع الفيديو" : "Include Audio (AAC)", isOn: $manager.activeProfile.audioEnabled)

                    HStack {
                        Picker(manager.isArabic ? "المظهر" : "Theme", selection: $manager.themePrefRaw) {
                            Text("Dark").tag(AppThemePreference.dark.rawValue)
                            Text("Light").tag(AppThemePreference.light.rawValue)
                            Text("System").tag(AppThemePreference.system.rawValue)
                        }
                        .pickerStyle(.segmented)

                        Picker(manager.isArabic ? "اللغة" : "Lang", selection: $manager.langPrefRaw) {
                            Text("العربية").tag(AppLanguagePreference.arabic.rawValue)
                            Text("English").tag(AppLanguagePreference.english.rawValue)
                        }
                        .pickerStyle(.segmented)
                    }

                    HStack {
                        Button(manager.isArabic ? "تصدير JSON" : "Export JSON") {
                            UIPasteboard.general.string = manager.exportProfilesJson()
                        }
                        .buttonStyle(.bordered)
                        Button(manager.isArabic ? "استيراد JSON" : "Import JSON") {
                            showImportAlert = true
                        }
                        .buttonStyle(.bordered)
                    }

                    HStack {
                        Spacer()
                        Button(manager.isArabic ? "حفظ وتطبيق" : "Save & Apply") {
                            manager.stopMicTest()
                            manager.saveActiveProfileChanges()
                            showSettings = false
                            if !manager.isStreaming {
                                Task { await manager.configureCaptureSession() }
                            }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .padding(18)
            }
            .frame(maxWidth: 480, maxHeight: 360)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        }
    }

    private var historySheet: some View {
        NavigationView {
            List {
                if manager.history.isEmpty {
                    Text(manager.isArabic ? "لا توجد جلسات مسجلة بعد." : "No recorded sessions yet.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(manager.history) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(item.profileName) — \(item.target)")
                                .font(.headline)
                            Text("\(item.resolutionLabel)@\(item.fps) (\(item.codec)) • \(item.durationSeconds)s • \(String(format: "%.1f", item.avgMbps)) Mbps • Re:\(item.reconnectCount)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle(manager.isArabic ? "سجل الجلسات" : "Stream History")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(manager.isArabic ? "مسح" : "Clear") { manager.clearHistory() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(manager.isArabic ? "إغلاق" : "Done") { showHistory = false }
                }
            }
        }
    }

    private var helpSheet: some View {
        NavigationView {
            ScrollView {
                Text(manager.isArabic
                     ? "1. اربط الماك والآيفون على نفس الهوتسبوت (أطفئ Maximize Compatibility لتعمل 5 GHz).\n\n2. في OBS أضف Media Source وأزل Local File.\n\n3. ضع في Input:\nsrt://0.0.0.0:9000?mode=listener&latency=50000\n\n4. اضغط بحث تلقائي ثم بدء البث."
                     : "1. Connect Mac and iPhone on the same 5 GHz Hotspot or LAN.\n\n2. In OBS add Media Source and uncheck Local File.\n\n3. Input URL:\nsrt://0.0.0.0:9000?mode=listener&latency=50000\n\n4. Tap Discover, Test Connection, and LIVE.")
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle(manager.isArabic ? "دليل إعداد OBS" : "OBS Setup Guide")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(manager.isArabic ? "إغلاق" : "Done") { showHelp = false }
                }
            }
        }
    }

    private func pickerRow<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            content()
        }
    }

    private var dimmerOverlay: some View {
        ZStack {
            Color.black.opacity(0.97).ignoresSafeArea()
            Text(manager.isArabic
                 ? "الوضع الليلي لتوفير البطارية وتقليل الحرارة\nاضغط مرتين لإظهار الشاشة"
                 : "Thermal & Battery Dimmer\nDouble-tap anywhere to wake")
                .multilineTextAlignment(.center)
                .font(.system(size: 14))
                .foregroundStyle(.white.opacity(0.35))
        }
        .onTapGesture(count: 2) {
            UIScreen.main.brightness = savedBrightness
            isDimmed = false
        }
    }
}
