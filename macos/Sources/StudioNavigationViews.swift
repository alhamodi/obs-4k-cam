import AppKit
import Charts
import SwiftUI

struct TopBroadcastStatusBar: View {
    @ObservedObject var vm: StudioViewModel
    @Environment(\.colorScheme) private var scheme

    private var obsDotColor: Color {
        switch vm.obsConnectionState {
        case .connected: return StudioPalette.previewGreen
        case .connecting: return StudioPalette.warningAmber
        case .authError: return StudioPalette.programRed
        case .disconnected: return StudioPalette.programRed
        }
    }

    private var obsStatusLabel: String {
        switch vm.obsConnectionState {
        case .connected:
            let ver = vm.obsStudioState?.snapshot.obsVersion ?? ""
            return "OBS \(ver) \(vm.isArabic ? "متصل" : "Connected")"
        case .connecting:
            return vm.isArabic ? "جاري الاتصال بـ OBS…" : "OBS Connecting…"
        case .authError:
            return vm.isArabic ? "خطأ مصادقة OBS" : "OBS Auth Error"
        case .disconnected:
            return vm.isArabic ? "OBS غير متصل" : "OBS Offline"
        }
    }

    var body: some View {
        HStack(spacing: 14) {
            // OBS Connection Status
            HStack(spacing: 6) {
                Circle()
                    .fill(obsDotColor)
                    .frame(width: 8, height: 8)
                Text(obsStatusLabel)
                    .font(.system(size: 12, weight: .semibold))
            }

            Divider().frame(height: 16)

            // Network Status
            HStack(spacing: 6) {
                Image(systemName: vm.discoveryActive ? "wifi" : "wifi.slash")
                    .foregroundStyle(vm.discoveryActive ? StudioPalette.decodingCyan : StudioPalette.warningAmber)
                Text(vm.selectedIp.isEmpty ? (vm.isArabic ? "لا توجد شبكة" : "No IP") : vm.selectedIp)
                    .font(.system(size: 11.5, design: .monospaced))
            }

            Divider().frame(height: 16)

            // Active Cameras
            HStack(spacing: 5) {
                Image(systemName: "video.fill")
                    .foregroundStyle(vm.liveCamerasCount > 0 ? StudioPalette.previewGreen : .secondary)
                Text("\(vm.liveCamerasCount)/\(vm.slots.count) \(vm.isArabic ? "نشطة" : "Live")")
                    .font(.system(size: 11.5, weight: .medium))
            }

            Divider().frame(height: 16)

            // Streaming & Recording Status
            if let obs = vm.obsStudioState {
                HStack(spacing: 8) {
                    if obs.snapshot.isStreaming {
                        Text("LIVE \(obs.streamTimecode)")
                            .font(.system(size: 11, weight: .heavy, design: .monospaced))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(StudioPalette.programRed, in: Capsule())
                            .foregroundStyle(.white)
                    } else {
                        Text(vm.isArabic ? "البث: متوقف" : "Stream: Off")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }

                    if obs.snapshot.isRecording {
                        Text("REC \(obs.recordTimecode)")
                            .font(.system(size: 11, weight: .heavy, design: .monospaced))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(StudioPalette.warningAmber, in: Capsule())
                            .foregroundStyle(.black)
                    } else {
                        Text(vm.isArabic ? "التسجيل: متوقف" : "Rec: Off")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                Text(vm.isArabic ? "البث / التسجيل: بانتظار OBS" : "Stream / Rec: Waiting OBS")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                vm.openAddCameraQrSheet()
            } label: {
                Label(vm.isArabic ? "+ إضافة كاميرا QR" : "+ ADD CAMERA", systemImage: "qrcode")
                    .font(.system(size: 11.5, weight: .bold))
            }
            .buttonStyle(.borderedProminent)
            .tint(StudioPalette.studioBlue)
            .controlSize(.small)

            // Real System Performance
            HStack(spacing: 10) {
                Text("RAM \(vm.systemPerf.appMemoryMb) MB")
                Text(String(format: "Load %.2f", vm.systemPerf.cpuLoadOneMin))
            }
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(StudioPalette.cardFill(for: scheme))
        .overlay(Rectangle().frame(height: 1).foregroundStyle(StudioPalette.cardBorder(for: scheme)), alignment: .bottom)
    }
}

// MARK: - 1. Dashboard View

struct DashboardWorkspaceView: View {
    @ObservedObject var vm: StudioViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(vm.isArabic ? "نظرة عامة على الاستوديو" : "Studio Overview")
                    .font(.title2.bold())

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 14)], spacing: 14) {
                    StudioCard {
                        VStack(alignment: .leading, spacing: 6) {
                            Label(vm.isArabic ? "حالة OBS Studio" : "OBS Studio", systemImage: "dot.radiowaves.left.and.right")
                                .font(.caption).foregroundStyle(.secondary)
                            Text(vm.obsStudioState != nil ? "OBS \(vm.obsStudioState!.snapshot.obsVersion)" : (vm.isArabic ? "غير متصل" : "Disconnected"))
                                .font(.title3.bold())
                                .foregroundStyle(vm.obsStudioState != nil ? StudioPalette.previewGreen : StudioPalette.programRed)
                            Text(vm.obsStudioState != nil
                                 ? "\(vm.isArabic ? "البرنامج:" : "Program:") \(vm.obsStudioState!.snapshot.activeScene)"
                                 : (vm.isArabic ? "افتح OBS وفعّل WebSocket 4455" : "Open OBS & enable WebSocket 4455"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }

                    StudioCard {
                        VStack(alignment: .leading, spacing: 6) {
                            Label(vm.isArabic ? "الكاميرات الفعّالة" : "Active Cameras", systemImage: "video.fill")
                                .font(.caption).foregroundStyle(.secondary)
                            Text("\(vm.liveCamerasCount) LIVE / \(vm.discoveredCamerasCount) \(vm.isArabic ? "مكتشفة" : "Discovered")")
                                .font(.title3.bold())
                            Text("\(vm.slots.count) \(vm.isArabic ? "قنوات مهيأة" : "Configured Slots")")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }

                    StudioCard {
                        VStack(alignment: .leading, spacing: 6) {
                            Label(vm.isArabic ? "أداء النظام الحقيقي" : "System Telemetry", systemImage: "cpu")
                                .font(.caption).foregroundStyle(.secondary)
                            Text("\(vm.systemPerf.appMemoryMb) MB / \(vm.systemPerf.totalRamGb) GB")
                                .font(.title3.bold())
                            Text(String(format: "Load Avg (1m): %.2f", vm.systemPerf.cpuLoadOneMin))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }

                    StudioCard {
                        VStack(alignment: .leading, spacing: 6) {
                            Label(vm.isArabic ? "الكاميرا الافتراضية" : "Virtual Camera", systemImage: "camera.aperture")
                                .font(.caption).foregroundStyle(.secondary)
                            Text(vm.virtualCameraStatus == .active ? (vm.isArabic ? "مفعّلة" : "Active") : (vm.isArabic ? "محجوبة (التوقيع)" : "Blocked (Signing)"))
                                .font(.title3.bold())
                                .foregroundStyle(vm.virtualCameraStatus == .active ? StudioPalette.previewGreen : StudioPalette.warningAmber)
                            Text(vm.virtualCameraStatus.label(arabic: vm.isArabic))
                                .font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                }

                StudioCard {
                    HStack(spacing: 12) {
                        Button(vm.isArabic ? "فتح استوديو الإنتاج" : "Open Production Studio") {
                            vm.selectedSection = .studio
                        }
                        .buttonStyle(.borderedProminent)

                        Button(vm.isArabic ? "تجهيز مشاهد OBS تلقائياً" : "Provision All OBS Scenes") {
                            vm.provisionAllObsScenes()
                        }
                        .buttonStyle(.bordered)
                        .disabled(vm.obsStudioState == nil)

                        Button(vm.isArabic ? "تشغيل فحص شامل" : "Run Diagnostics") {
                            Task { await vm.runDiagnostics() }
                        }
                        .buttonStyle(.bordered)
                    }
                }

                if vm.slots.allSatisfy({ !$0.isConnected && $0.device == nil }) {
                    EmptyStudioStateView(
                        icon: "iphone.radiowaves.left.and.right",
                        title: vm.isArabic ? "لا توجد هواتف متصلة حالياً" : "No Connected Cameras Yet",
                        message: vm.isArabic
                            ? "افتح تطبيق OBS 4K Cam على الآيفون أو الأندرويد على نفس شبكة Wi-Fi أو Hotspot (5 GHz) ليظهر هنا بالبيانات الفعلية."
                            : "Launch OBS 4K Cam on iPhone or Android on the same Wi-Fi / 5 GHz Hotspot to discover and stream live video.",
                        actionTitle: vm.isArabic ? "عرض رمز QR والربط" : "Open Connection Setup"
                    ) {
                        vm.selectedSection = .cameras
                    }
                }
            }
            .padding(20)
        }
    }
}

// MARK: - 2. Production Studio (Main Camera Wall + Director Switcher)

struct ProductionStudioView: View {
    @ObservedObject var vm: StudioViewModel
    @ObservedObject var previewManager: SrtVideoPreviewManager

    private var visibleSlots: [CameraSlot] {
        switch vm.wallMode {
        case .solo:
            if let s = vm.selectedSlot { return [s] }
            return vm.slots.first.map { [$0] } ?? []
        case .two, .four, .six, .eight:
            return Array(vm.slots.prefix(vm.wallMode.maxVisible))
        }
    }

    private var previewMonitorSlot: CameraSlot? {
        vm.slots.first(where: { $0.tally == .preview }) ?? vm.selectedSlot ?? vm.slots.first
    }

    private var programMonitorSlot: CameraSlot? {
        vm.slots.first(where: { $0.tally == .program }) ?? vm.slots.first(where: { $0.connectionState == .live })
    }

    var body: some View {
        VStack(spacing: 12) {
            // Dual ATEM-Style Preview & Program Monitors
            HStack(spacing: 12) {
                BroadcastMonitorBanner(
                    title: "PREVIEW",
                    accent: StudioPalette.previewGreen,
                    slot: previewMonitorSlot,
                    sceneName: vm.obsStudioState?.snapshot.previewScene ?? (vm.isArabic ? "اختر كاميرا" : "Select Camera"),
                    image: previewMonitorSlot.flatMap { previewManager.liveFrames[$0.id] },
                    arabic: vm.isArabic
                )
                BroadcastMonitorBanner(
                    title: "PROGRAM • ON AIR",
                    accent: StudioPalette.programRed,
                    slot: programMonitorSlot,
                    sceneName: vm.obsStudioState?.snapshot.activeScene ?? (vm.isArabic ? "OBS غير متصل" : "OBS Offline"),
                    image: programMonitorSlot.flatMap { previewManager.liveFrames[$0.id] },
                    arabic: vm.isArabic
                )
            }
            .frame(height: 152)

            // Wall Mode Bar
            HStack {
                Text(vm.isArabic ? "شاشات المعاينة المتعددة (Multiview)" : "Multiview Camera Wall")
                    .font(.headline)
                Spacer()
                Picker("", selection: $vm.wallMode) {
                    Text(vm.isArabic ? "2 كاميرات" : "2 Cams").tag(StudioWallMode.two)
                    Text(vm.isArabic ? "4 كاميرات" : "4 Cams").tag(StudioWallMode.four)
                    Text(vm.isArabic ? "6 كاميرات" : "6 Cams").tag(StudioWallMode.six)
                    Text(vm.isArabic ? "8 كاميرات" : "8 Cams").tag(StudioWallMode.eight)
                    Text(vm.isArabic ? "معاينة كبيرة" : "Solo").tag(StudioWallMode.solo)
                }
                .pickerStyle(.segmented)
                .frame(width: 390)
            }

            // Main Camera Wall Grid
            ScrollView {
                let cols = Array(repeating: GridItem(.flexible(), spacing: 12), count: vm.wallMode.columnCount)
                LazyVGrid(columns: cols, spacing: 12) {
                    ForEach(visibleSlots) { slot in
                        BroadcastCameraTile(
                            slot: slot,
                            isSelected: slot.id == vm.selectedSlotId,
                            image: previewManager.liveFrames[slot.id],
                            obsConnected: vm.obsStudioState != nil,
                            arabic: vm.isArabic,
                            onSelect: { vm.selectedSlotId = slot.id },
                            onPreview: { vm.sendSlotToPreview(slot) },
                            onCut: { vm.cutToSlot(slot) },
                            onToggleReceiver: { vm.toggleIngestReceiver(forSlot: slot) },
                            onWebRtcTelemetry: { slotId, tel in vm.ingestWebRtcTelemetry(slotId: slotId, telemetry: tel) }
                        )
                    }
                }
            }

            // Broadcast Production Control Switcher
            BroadcastProductionSwitcher(vm: vm)
        }
        .padding(18)
    }
}

struct BroadcastCameraTile: View {
    let slot: CameraSlot
    let isSelected: Bool
    let image: NSImage?
    let obsConnected: Bool
    let arabic: Bool
    let onSelect: () -> Void
    let onPreview: () -> Void
    let onCut: () -> Void
    let onToggleReceiver: () -> Void
    let onWebRtcTelemetry: @MainActor (String, WebRtcTelemetry) -> Void

    private var tallyBorderColor: Color? {
        switch slot.tally {
        case .program: return StudioPalette.programRed
        case .preview: return StudioPalette.previewGreen
        case .none: return isSelected ? StudioPalette.studioBlue : nil
        }
    }

    var body: some View {
        StudioCard(borderColor: tallyBorderColor, borderWidth: slot.tally == .none ? (isSelected ? 2 : 1) : 3.5) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("CAM \(slot.slotNumber)")
                        .font(.system(size: 11, weight: .heavy, design: .monospaced))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
                    Text(slot.customName)
                        .font(.subheadline.bold())
                        .lineLimit(1)
                    Text(slot.transportType.rawValue)
                        .font(.system(size: 9.5, weight: .bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(slot.transportType == .webrtc ? StudioPalette.studioBlue.opacity(0.24) : Color.primary.opacity(0.08), in: Capsule())
                    Spacer()
                    CameraStateBadge(state: slot.connectionState, arabic: arabic)
                    TallyBadgeView(tally: slot.tally, arabic: arabic)
                }

                // Video Frame Area (Real WebRTC live view OR Real SRT Decoded Frames OR Diagnostic Card)
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.black.opacity(0.85))

                    if slot.transportType == .webrtc, let rtcUrl = slot.webrtcReceiverUrl {
                        WebRtcPreviewView(urlString: rtcUrl, slotId: slot.id, onTelemetry: onWebRtcTelemetry)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    } else if let image, slot.connectionState == .live || slot.connectionState == .decoding {
                        Image(nsImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    } else {
                        VStack(spacing: 6) {
                            Image(systemName: slot.connectionState == .error ? "exclamationmark.triangle.fill" : "video.slash")
                                .font(.title2)
                                .foregroundStyle(StudioPalette.statusColor(for: slot.connectionState))
                            Text(signalDiagnosticText)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.82))
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 12)
                            Text("SRT :\(slot.srtPort) → \(slot.routingMode == .studioRelay ? "Relay :\(slot.relayPort)" : "OBS Direct")")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.gray)
                        }
                    }
                }
                .aspectRatio(16.0 / 9.0, contentMode: .fit)

                // Telemetry + Audio Meter + OBS Verification Strip
                HStack(spacing: 8) {
                    if let obsTel = slot.obsTelemetry, obsTel.isReceivingVideo {
                        Text("OBS \(obsTel.isReceivingAudio ? "V+A" : "VID") LIVE")
                            .font(.system(size: 9.5, weight: .black, design: .monospaced))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(StudioPalette.previewGreen.opacity(0.24), in: Capsule())
                            .foregroundStyle(StudioPalette.previewGreen)
                    }
                    if let ws = slot.webrtcStats, slot.transportType == .webrtc {
                        MetricChipView(label: "WebRTC", value: "\(ws.width)x\(ws.height)@\(ws.fps)")
                        MetricChipView(label: "RATE", value: "\(ws.bitrateKbps)k")
                        MetricChipView(label: "RTT", value: "\(ws.rttMs)ms")
                    } else if let dev = slot.device {
                        MetricChipView(label: "RES/FPS", value: "\(dev.resolution)@\(Int(max(slot.diagnostics.decodedFps, Double(dev.fps))))")
                        MetricChipView(label: "RATE", value: String(format: "%.1fM", dev.mbps))
                        MetricChipView(label: "RTT", value: "\(dev.rttMs)ms")
                    } else {
                        MetricChipView(label: "PORT", value: ":\(slot.srtPort)")
                        MetricChipView(label: "DEC FPS", value: String(format: "%.1f", slot.diagnostics.decodedFps))
                    }

                    // Inline Live Audio Meter Bar
                    let level = max(slot.obsTelemetry?.audioLevel ?? 0, slot.audio.isMuted ? 0 : 0.15)
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color.primary.opacity(0.1))
                        .frame(width: 44, height: 8)
                        .overlay(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 3)
                                .fill(slot.audio.isMuted ? Color.gray : StudioPalette.previewGreen)
                                .frame(width: max(3, 44 * min(1.0, CGFloat(level))))
                        }

                    Spacer()
                    if slot.transportType == .srt {
                        Button(slot.diagnostics.decoderStatus == "Running"
                               ? (arabic ? "إيقاف الاستقبال" : "Stop Ingest")
                               : (arabic ? "فتح الاستقبال" : "Start Ingest")) {
                            onToggleReceiver()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    Button("PRV") { onPreview() }
                        .buttonStyle(.bordered)
                        .tint(StudioPalette.previewGreen)
                        .controlSize(.small)
                        .disabled(!obsConnected)

                    Button("CUT") { onCut() }
                        .buttonStyle(.borderedProminent)
                        .tint(StudioPalette.programRed)
                        .controlSize(.small)
                        .disabled(!obsConnected)
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { onSelect() }
    }

    private var signalDiagnosticText: String {
        if let err = slot.diagnostics.lastError, !err.isEmpty {
            return err
        }
        switch slot.connectionState {
        case .discovered:
            return arabic ? "تم اكتشاف الهاتف عبر الشبكة — اضغط بدء البث في الهاتف وشغّل الاستقبال" : "Device discovered — start SRT on phone & start ingest"
        case .connecting:
            return arabic ? "بانتظار مصافحة SRT من الهاتف على منفذ \(slot.srtPort)…" : "Listening for SRT handshake on port \(slot.srtPort)…"
        case .receiving:
            return arabic ? "تصل حزم SRT — بانتظار أول إطار مفتاحي…" : "Receiving SRT stream — awaiting keyframe…"
        case .reconnecting:
            return arabic ? "انقطع وصول الإطارات لأكثر من 3 ثوانٍ — جاري إعادة الربط" : "Frame timeout (>3s) — reconnecting"
        default:
            return arabic ? "لا توجد إشارة فيديو واردة" : "No Active Video Signal"
        }
    }
}

struct BroadcastProductionSwitcher: View {
    @ObservedObject var vm: StudioViewModel

    private var obsConnected: Bool { vm.obsStudioState != nil }

    var body: some View {
        StudioCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 16) {
                    // Authoritative OBS Preview vs Program Monitors
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("PREVIEW")
                                .font(.system(size: 10, weight: .heavy))
                                .foregroundStyle(StudioPalette.previewGreen)
                            Text(vm.obsStudioState?.snapshot.previewScene ?? (vm.isArabic ? "Studio Mode معطّل" : "Studio Mode Off"))
                                .font(.system(size: 13, weight: .bold))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(StudioPalette.previewGreen.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(StudioPalette.previewGreen.opacity(0.6), lineWidth: 1))

                        Image(systemName: "arrow.right")
                            .foregroundStyle(.secondary)

                        VStack(alignment: .leading, spacing: 2) {
                            Text("PROGRAM")
                                .font(.system(size: 10, weight: .heavy))
                                .foregroundStyle(StudioPalette.programRed)
                            Text(vm.obsStudioState?.snapshot.activeScene ?? (vm.isArabic ? "OBS غير متصل" : "OBS Disconnected"))
                                .font(.system(size: 13, weight: .bold))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(StudioPalette.programRed.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(StudioPalette.programRed.opacity(0.6), lineWidth: 1))
                    }

                    Spacer()

                    if let state = vm.obsStudioState {
                        HStack(spacing: 10) {
                            Picker(vm.isArabic ? "المشهد" : "Scene", selection: Binding(
                                get: { state.snapshot.activeScene },
                                set: { vm.selectProgramScene($0) }
                            )) {
                                ForEach(state.scenes, id: \.self) { scene in
                                    Text(scene).tag(scene)
                                }
                            }
                            .frame(width: 170)

                            Picker("", selection: $vm.selectedTransitionName) {
                                ForEach(state.transitions.isEmpty ? ["Cut", "Fade"] : state.transitions, id: \.self) { t in
                                    Text(t).tag(t)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 110)

                            HStack(spacing: 4) {
                                Text("\(vm.transitionDurationMs) ms")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                Stepper("", value: $vm.transitionDurationMs, in: 50...2000, step: 50)
                                    .labelsHidden()
                            }
                        }
                    } else {
                        Text(vm.isArabic ? "أدوات الإخراج معطّلة حتى يتصل OBS Studio" : "Switcher controls locked until OBS Studio connects")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }

                HStack(spacing: 10) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(vm.slots) { slot in
                                Button {
                                    vm.sendSlotToPreview(slot)
                                } label: {
                                    VStack(spacing: 2) {
                                        Text("CAM \(slot.slotNumber)")
                                            .font(.system(size: 11, weight: .bold))
                                        Text(slot.customName)
                                            .font(.system(size: 10))
                                            .lineLimit(1)
                                    }
                                    .frame(minWidth: 76, minHeight: 36)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(slot.tally == .program ? StudioPalette.programRed : (slot.tally == .preview ? StudioPalette.previewGreen : Color.gray.opacity(0.4)))
                                .disabled(!obsConnected)
                                .keyboardShortcut(KeyEquivalent(Character("\(min(9, max(1, slot.slotNumber)))")), modifiers: .command)
                            }
                        }
                    }

                    Spacer()

                    Button {
                        vm.performCut()
                    } label: {
                        Text("CUT")
                            .font(.system(size: 14, weight: .black))
                            .frame(width: 96, height: 38)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(StudioPalette.programRed)
                    .disabled(!obsConnected)
                    .keyboardShortcut(.return, modifiers: .command)

                    Button {
                        vm.performAutoTransition()
                    } label: {
                        Text("AUTO")
                            .font(.system(size: 14, weight: .black))
                            .frame(width: 96, height: 38)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(StudioPalette.warningAmber)
                    .disabled(!obsConnected)
                    .keyboardShortcut("t", modifiers: .command)
                }
            }
        }
    }
}

struct BroadcastMonitorBanner: View {
    let title: String
    let accent: Color
    let slot: CameraSlot?
    let sceneName: String
    let image: NSImage?
    let arabic: Bool

    var body: some View {
        StudioCard(borderColor: accent, borderWidth: 2) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.black.opacity(0.9))
                    if let image {
                        Image(nsImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    } else {
                        VStack(spacing: 4) {
                            Image(systemName: slot?.connectionState == .live ? "waveform" : "video.slash")
                                .font(.title3)
                                .foregroundStyle(accent)
                            Text(slot.map { "CAM \($0.slotNumber) • \($0.customName)" } ?? (arabic ? "فارغ" : "Empty"))
                                .font(.caption2.monospaced())
                                .foregroundStyle(.white.opacity(0.8))
                        }
                    }
                }
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .frame(maxHeight: 124)

                VStack(alignment: .leading, spacing: 6) {
                    Text(title)
                        .font(.system(size: 11, weight: .black, design: .monospaced))
                        .foregroundStyle(accent)
                    Text(sceneName)
                        .font(.headline)
                        .lineLimit(1)
                    if let obsTel = slot?.obsTelemetry, obsTel.isReceivingVideo {
                        Text("OBS: \(obsTel.width)x\(obsTel.height)@\(obsTel.fps) • Audio \(obsTel.isReceivingAudio ? "OK" : "Silent")")
                            .font(.caption.monospaced())
                            .foregroundStyle(StudioPalette.previewGreen)
                    } else if let s = slot {
                        Text("\(s.transportType.rawValue) • \(s.connectionState.rawValue.uppercased())")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
        }
    }
}

// MARK: - 3. Cameras Management Workspace

struct CamerasManagementView: View {
    @ObservedObject var vm: StudioViewModel

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(vm.isArabic ? "القنوات (4–8 كاميرات)" : "Camera Slots (4–8)")
                        .font(.headline)
                    Spacer()
                    Button("+ \(vm.isArabic ? "إضافة" : "Add")") {
                        vm.addCameraSlot()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(vm.slots.count >= CameraRegistryEngine.maxSlots)
                }

                List(vm.slots, selection: Binding(
                    get: { vm.selectedSlotId },
                    set: { if let id = $0 { vm.selectedSlotId = id } }
                )) { slot in
                    HStack(spacing: 10) {
                        Circle()
                            .fill(StudioPalette.statusColor(for: slot.connectionState))
                            .frame(width: 9, height: 9)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("CAM \(slot.slotNumber) — \(slot.customName)")
                                .font(.subheadline.bold())
                            Text("SRT :\(slot.srtPort) • \(slot.connectionState.label(arabic: vm.isArabic))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        TallyBadgeView(tally: slot.tally, arabic: vm.isArabic)
                    }
                    .padding(.vertical, 4)
                    .tag(slot.id)
                }
                .listStyle(.inset)
            }
            .frame(width: 340)

            if let idx = vm.slots.firstIndex(where: { $0.id == vm.selectedSlotId }) {
                ScrollView {
                    CameraDetailEditor(vm: vm, slotIndex: idx)
                }
            }
        }
        .padding(18)
    }
}

struct CameraDetailEditor: View {
    @ObservedObject var vm: StudioViewModel
    let slotIndex: Int

    var body: some View {
        let slot = vm.slots[slotIndex]
        let callerUrl = SrtUrlBuilder.callerUrl(hostIp: vm.selectedIp, port: slot.srtPort)

        VStack(alignment: .leading, spacing: 14) {
            StudioCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("CAM \(slot.slotNumber) — \(slot.customName)")
                            .font(.title3.bold())
                        Spacer()
                        CameraStateBadge(state: slot.connectionState, arabic: vm.isArabic)
                        if vm.slots.count > CameraRegistryEngine.minSlots {
                            Button(role: .destructive) {
                                vm.removeSlot(id: slot.id)
                            } label: {
                                Label(vm.isArabic ? "حذف القناة" : "Delete Slot", systemImage: "trash")
                            }
                            .buttonStyle(.bordered)
                        }
                    }

                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(vm.isArabic ? "اسم الكاميرا" : "Camera Name").font(.caption).foregroundStyle(.secondary)
                            TextField("Camera Name", text: Binding(
                                get: { vm.slots[slotIndex].customName },
                                set: { vm.slots[slotIndex].customName = $0 }
                            ))
                            .textFieldStyle(.roundedBorder)
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text(vm.isArabic ? "منفذ SRT" : "SRT Port").font(.caption).foregroundStyle(.secondary)
                            TextField("9000", value: Binding(
                                get: { vm.slots[slotIndex].srtPort },
                                set: { vm.slots[slotIndex].srtPort = $0; vm.syncSlotPortChange(at: slotIndex) }
                            ), format: .number)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 96)
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text(vm.isArabic ? "مسار التكامل مع OBS" : "OBS Routing Mode").font(.caption).foregroundStyle(.secondary)
                            Picker("", selection: Binding(
                                get: { vm.slots[slotIndex].routingMode },
                                set: { mode in
                                    vm.slots[slotIndex].routingMode = mode
                                    vm.reconfigureSlotRouting(at: slotIndex)
                                }
                            )) {
                                Text(vm.isArabic ? "Studio Relay (معاينة + OBS بلا تعارض)" : "Studio Relay (Preview + OBS)").tag(ObsRoutingMode.studioRelay)
                                Text(vm.isArabic ? "Direct OBS (استقبال OBS مباشر)" : "Direct OBS Listener").tag(ObsRoutingMode.directObs)
                            }
                            .labelsHidden()
                            .frame(width: 240)
                        }
                    }

                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(vm.isArabic ? "عنوان اتصال الهاتف (Caller)" : "Phone SRT Target").font(.caption).foregroundStyle(.secondary)
                            Text(callerUrl)
                                .font(.system(size: 12, design: .monospaced))
                                .textSelection(.enabled)
                            Text("\(vm.isArabic ? "عنوان مصدر OBS:" : "OBS Input URL:") \(slot.effectiveObsInputUrl)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                        Spacer()
                        if let qr = QrCodeHelper.renderImage(text: callerUrl, size: 96) {
                            Image(nsImage: qr)
                                .interpolation(.none)
                                .resizable()
                                .frame(width: 96, height: 96)
                                .background(Color.white)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                    }

                    HStack(spacing: 10) {
                        Button(slot.diagnostics.decoderStatus == "Running"
                               ? (vm.isArabic ? "إيقاف الاستقبال" : "Stop Ingest")
                               : (vm.isArabic ? "بدء استقبال SRT" : "Start SRT Ingest")) {
                            vm.toggleIngestReceiver(forSlot: slot)
                        }
                        .buttonStyle(.borderedProminent)

                        Button(vm.isArabic ? "اختبار الاتصال" : "Test & Verify") {
                            Task { await vm.testSlotConnection(slot: slot) }
                        }
                        .buttonStyle(.bordered)

                        Button(vm.isArabic ? "إضافة / تحديث في OBS" : "Add / Update in OBS") {
                            vm.addOrUpdateCameraInObs(slot: slot)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(StudioPalette.previewGreen)
                        .disabled(vm.obsStudioState == nil)

                        if slot.obsVerification?.inputExists == true {
                            Button(vm.isArabic ? "حذف من OBS" : "Remove from OBS", role: .destructive) {
                                vm.removeCameraFromObs(slot: slot)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
            }

            // Camera Operator Remote Control
            StudioCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text(vm.isArabic ? "تحكم مشغّل الكاميرا عن بُعد (Camera Operator)" : "Remote Camera Operator Controls")
                        .font(.headline)

                    if let dev = slot.device {
                        Text("\(dev.name) (\(dev.platform)) • IP: \(dev.ip) • Bat: \(dev.batteryPct)% • Temp: \(dev.tempC > 0 ? "\(Int(dev.tempC))°C" : "N/A")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text(vm.isArabic ? "لم يتم ربط هاتف بهذه القناة عبر UDP 9001 بعد" : "No phone bound to this slot via UDP 9001 yet")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    HStack(spacing: 8) {
                        Button(vm.isArabic ? "تطبيق الاسم على الهاتف" : "Push Name") {
                            vm.sendRemoteCommand(to: slot, payload: RemoteCommandBuilder.rename(slot.customName))
                        }.buttonStyle(.bordered)

                        Button(vm.isArabic ? "تطبيق المنفذ على الهاتف" : "Push Port") {
                            vm.sendRemoteCommand(to: slot, payload: RemoteCommandBuilder.setPort(slot.srtPort))
                        }.buttonStyle(.bordered)

                        Button("4K 30fps") {
                            vm.sendRemoteCommand(to: slot, payload: RemoteCommandBuilder.setVideo(resolution: "4K", fps: 30, bitrateMbps: 16, codec: "HEVC"))
                        }.buttonStyle(.bordered)

                        Button("1080p 60fps") {
                            vm.sendRemoteCommand(to: slot, payload: RemoteCommandBuilder.setVideo(resolution: "1080p", fps: 60, bitrateMbps: 12, codec: "HEVC"))
                        }.buttonStyle(.bordered)

                        Button(vm.isArabic ? "بدء البث" : "Start") {
                            vm.sendRemoteCommand(to: slot, payload: RemoteCommandBuilder.startStream())
                        }.buttonStyle(.borderedProminent).tint(StudioPalette.previewGreen)

                        Button(vm.isArabic ? "إيقاف" : "Stop") {
                            vm.sendRemoteCommand(to: slot, payload: RemoteCommandBuilder.stopStream())
                        }.buttonStyle(.bordered).tint(StudioPalette.programRed)
                    }
                    .disabled(slot.assignedDeviceId == nil)
                }
            }
        }
    }
}

// MARK: - 4. OBS Control Panel

struct ObsControlWorkspaceView: View {
    @ObservedObject var vm: StudioViewModel

    private var statusColor: Color {
        switch vm.obsConnectionState {
        case .connected: return StudioPalette.previewGreen
        case .connecting: return StudioPalette.warningAmber
        case .authError: return StudioPalette.programRed
        case .disconnected: return StudioPalette.programRed
        }
    }

    private var statusTitle: String {
        switch vm.obsConnectionState {
        case .connected: return vm.isArabic ? "متصل بـ OBS Studio" : "OBS Studio Connected"
        case .connecting: return vm.isArabic ? "جاري الاتصال بـ OBS Studio…" : "Connecting to OBS…"
        case .authError: return vm.isArabic ? "خطأ في كلمة مرور OBS WebSocket" : "OBS Authentication Failed"
        case .disconnected: return vm.isArabic ? "OBS غير متصل" : "OBS Studio Disconnected"
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text(vm.isArabic ? "التحكم المباشر بـ OBS Studio" : "OBS Studio WebSocket v5 Control")
                        .font(.title2.bold())
                    Spacer()
                    Button(vm.isArabic ? "إعادة الاتصال" : "Reconnect") {
                        Task { await vm.testObsConnection(saveOnSuccess: false) }
                    }
                    .buttonStyle(.bordered)
                    .disabled(vm.obsTestInProgress)

                    Button(vm.isArabic ? "تجهيز كل المشاهد والمصادر" : "Provision All Scenes") {
                        vm.provisionAllObsScenes()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(vm.obsStudioState == nil || vm.obsConnectionBusy)
                }

                // Connection Status & Diagnostics Card
                StudioCard {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            Circle().fill(statusColor).frame(width: 11, height: 11)
                            Text(statusTitle)
                                .font(.headline)
                                .foregroundStyle(statusColor)
                            Spacer()
                            if let state = vm.obsStudioState {
                                Text("OBS \(state.snapshot.obsVersion) • WS v\(state.obsWebSocketVersion) • \(String(format: "%.1f", state.activeFps)) FPS • CPU \(String(format: "%.1f", state.cpuUsage))%")
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("127.0.0.1:\(vm.obsWsPort)")
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                        }

                        if let lastOk = vm.obsLastConnectedAt {
                            Text("\(vm.isArabic ? "آخر اتصال ناجح:" : "Last Connected:") \(lastOk.formatted(date: .omitted, time: .standard))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        if !vm.obsDiagnosticDetail.isEmpty {
                            Text(vm.obsDiagnosticDetail)
                                .font(.caption)
                                .foregroundStyle(vm.obsConnectionState == .connected ? .secondary : statusColor)
                                .textSelection(.enabled)
                        }
                    }
                }

                // Authentication & Port Settings Card
                StudioCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(vm.isArabic ? "إعدادات ومصادقة OBS WebSocket v5" : "OBS WebSocket v5 Authentication & Port")
                            .font(.headline)

                        HStack(spacing: 10) {
                            Text(vm.isArabic ? "المنفذ:" : "Port:")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            TextField("4455", value: $vm.obsWsPort, format: .number)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 84)

                            SecureField(vm.isArabic ? "كلمة مرور OBS WebSocket" : "OBS WebSocket Password", text: $vm.obsWsPassword)
                                .textFieldStyle(.roundedBorder)
                                .frame(maxWidth: 300)

                            Button(vm.isArabic ? "اختبار الاتصال" : "Test Connection") {
                                Task { await vm.testObsConnection(saveOnSuccess: false) }
                            }
                            .buttonStyle(.bordered)
                            .disabled(vm.obsTestInProgress)

                            Button(vm.isArabic ? "اختبار وحفظ في Keychain" : "Test & Save Keychain") {
                                Task { await vm.testObsConnection(saveOnSuccess: true) }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(vm.obsTestInProgress)

                            if vm.passwordSavedInKeychain {
                                Button(vm.isArabic ? "حذف كلمة المرور" : "Clear", role: .destructive) {
                                    vm.clearPasswordFromKeychain()
                                }
                                .buttonStyle(.bordered)
                            }
                        }

                        if let err = vm.obsLastError, !err.isEmpty {
                            Text(err)
                                .font(.caption)
                                .foregroundStyle(StudioPalette.programRed)
                        } else if !vm.obsStatusMessage.isEmpty {
                            Text(vm.obsStatusMessage)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                // Live OBS Scenes & Inputs Inspection
                if let state = vm.obsStudioState {
                    StudioCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(vm.isArabic
                                 ? "المشاهد والمصادر الحية في OBS (\(state.scenes.count) مشاهد • \(state.allInputs.count) مصادر)"
                                 : "Live OBS Scenes & Inputs (\(state.scenes.count) scenes • \(state.allInputs.count) inputs)")
                                .font(.headline)
                            Text("\(vm.isArabic ? "المشاهد:" : "Scenes:") \(state.scenes.joined(separator: "  •  "))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(state.allInputs) { inp in
                                        Text("\(inp.inputName) [\(inp.inputKind)]")
                                            .font(.system(size: 11, design: .monospaced))
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(Color.secondary.opacity(0.14), in: Capsule())
                                    }
                                }
                            }
                        }
                    }
                }

                StudioCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(vm.isArabic ? "حالة مصادر الكاميرات داخل OBS" : "Per-Camera OBS Media Source Sync")
                            .font(.headline)

                        ForEach(vm.slots) { slot in
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(slot.obsInputName) → \(slot.obsSceneName)")
                                        .font(.subheadline.bold())
                                    Text(slot.effectiveObsInputUrl)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if let v = slot.obsVerification {
                                    Text("\(v.inputExists ? "Input OK" : "Missing") • \(v.attachedToScene ? "In Scene" : "Detached") • \(v.mediaState)")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(v.isHealthyPlaying ? StudioPalette.previewGreen : StudioPalette.warningAmber)
                                } else {
                                    Text(vm.isArabic ? "غير متزامن بعد" : "Not Verified Yet")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }

                                Button(vm.isArabic ? "مزامنة" : "Sync") {
                                    vm.addOrUpdateCameraInObs(slot: slot)
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(vm.obsStudioState == nil)

                                Button(vm.isArabic ? "إعادة تشغيل" : "Restart") {
                                    vm.restartCameraInObs(slot: slot)
                                }
                                .buttonStyle(.bordered)
                                .disabled(vm.obsStudioState == nil || slot.obsVerification?.inputExists != true)

                                Button(vm.isArabic ? "حذف" : "Remove", role: .destructive) {
                                    vm.removeCameraFromObs(slot: slot)
                                }
                                .buttonStyle(.bordered)
                                .disabled(vm.obsStudioState == nil || slot.obsVerification?.inputExists != true)
                            }
                            .padding(.vertical, 4)
                            if slot.id != vm.slots.last?.id { Divider() }
                        }
                    }
                }
            }
            .padding(18)
        }
    }
}

// MARK: - 5. Audio Mixer

struct AudioMixerWorkspaceView: View {
    @ObservedObject var vm: StudioViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(vm.isArabic ? "خلاط الصوت الاحترافي" : "Broadcast Audio Mixer")
                    .font(.title2.bold())

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 225), spacing: 14)], spacing: 14) {
                    ForEach(vm.slots.indices, id: \.self) { idx in
                        let slot = vm.slots[idx]
                        StudioCard {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text("CAM \(slot.slotNumber) • \(slot.customName)")
                                        .font(.subheadline.bold())
                                        .lineLimit(1)
                                    Spacer()
                                    if slot.audio.dropoutDetected {
                                        Text(vm.isArabic ? "انقطاع صوت" : "DROPOUT")
                                            .font(.system(size: 9.5, weight: .black))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(StudioPalette.warningAmber, in: Capsule())
                                            .foregroundStyle(.black)
                                    }
                                }

                                AudioLevelBarView(
                                    db: slot.audio.liveLevelDb,
                                    muted: slot.audio.isMuted || (slot.device?.audioMuted ?? false),
                                    dropout: slot.audio.dropoutDetected
                                )

                                VStack(alignment: .leading, spacing: 4) {
                                    Text(String(format: "OBS Gain: %.1f dB", slot.audio.volumeDb))
                                        .font(.system(size: 11, design: .monospaced))
                                    Slider(
                                        value: Binding(
                                            get: { vm.slots[idx].audio.volumeDb },
                                            set: { vm.slots[idx].audio.volumeDb = $0 }
                                        ),
                                        in: -60...0,
                                        onEditingChanged: { editing in
                                            if !editing { vm.applyObsVolume(slotIndex: idx) }
                                        }
                                    )
                                    .disabled(vm.obsStudioState == nil)
                                }

                                HStack {
                                    Button(slot.audio.isMuted
                                           ? (vm.isArabic ? "إلغاء كتم OBS" : "Unmute OBS")
                                           : (vm.isArabic ? "كتم OBS" : "Mute OBS")) {
                                        vm.toggleObsMute(slotIndex: idx)
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(slot.audio.isMuted ? StudioPalette.programRed : .gray)
                                    .controlSize(.small)
                                    .disabled(vm.obsStudioState == nil)

                                    Button((slot.device?.audioMuted ?? false) ? "Mic ON" : "Mute Phone") {
                                        let mute = !(slot.device?.audioMuted ?? false)
                                        vm.sendRemoteCommand(to: slot, payload: RemoteCommandBuilder.setMute(mute))
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .disabled(slot.assignedDeviceId == nil)
                                }

                                HStack {
                                    Text("Sync: \(slot.audio.syncOffsetMs) ms")
                                        .font(.system(size: 11, design: .monospaced))
                                    Spacer()
                                    Stepper("", value: Binding(
                                        get: { vm.slots[idx].audio.syncOffsetMs },
                                        set: { val in
                                            vm.slots[idx].audio.syncOffsetMs = val
                                            vm.applyObsSyncOffset(slotIndex: idx)
                                        }
                                    ), in: -500...500, step: 10)
                                    .labelsHidden()
                                    .disabled(vm.obsStudioState == nil)
                                }
                            }
                        }
                    }
                }
            }
            .padding(18)
        }
    }
}

// MARK: - 6. Network Monitor

struct NetworkMonitorWorkspaceView: View {
    @ObservedObject var vm: StudioViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(vm.isArabic ? "مراقبة الشبكة والمنافذ" : "Network & Port Monitor")
                    .font(.title2.bold())

                StudioCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(vm.isArabic ? "واجهات الشبكة النشطة على الماك" : "Active Mac IPv4 Interfaces")
                            .font(.headline)
                        if vm.interfaces.isEmpty {
                            Text(vm.isArabic ? "لا توجد شبكة نشطة" : "No active network interface")
                                .foregroundStyle(StudioPalette.warningAmber)
                        } else {
                            ForEach(vm.interfaces) { iface in
                                HStack {
                                    Text(iface.name).font(.system(size: 12, weight: .bold, design: .monospaced))
                                    Text(iface.ip).font(.system(size: 12, design: .monospaced))
                                    Spacer()
                                    Text(iface.netmask).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }

                if let slot = vm.selectedSlot {
                    StudioCard {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("\(vm.isArabic ? "الرسم البياني للبت ريت:" : "Live Bitrate Chart:") CAM \(slot.slotNumber) — \(slot.customName)")
                                .font(.headline)
                            if slot.telemetryHistory.isEmpty {
                                Text(vm.isArabic ? "بانتظار وصول إحصائيات Telemetry حية من الهاتف" : "Waiting for live telemetry from device")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, minHeight: 140)
                            } else {
                                Chart(slot.telemetryHistory) { point in
                                    LineMark(x: .value("Time", point.timestamp), y: .value("Mbps", point.mbps))
                                        .foregroundStyle(StudioPalette.decodingCyan)
                                    AreaMark(x: .value("Time", point.timestamp), y: .value("Mbps", point.mbps))
                                        .foregroundStyle(StudioPalette.decodingCyan.opacity(0.18))
                                }
                                .frame(height: 150)
                            }
                        }
                    }
                }

                StudioCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(vm.isArabic ? "خريطة المنافذ المخصصة" : "Allocated Port Map")
                            .font(.headline)
                        ForEach(vm.slots) { slot in
                            HStack {
                                Text("CAM \(slot.slotNumber)").font(.caption.bold()).frame(width: 56, alignment: .leading)
                                Text("SRT In: \(slot.srtPort)").font(.system(size: 11.5, design: .monospaced))
                                Text("Relay Out: \(slot.relayPort)").font(.system(size: 11.5, design: .monospaced)).foregroundStyle(.secondary)
                                Spacer()
                                CameraStateBadge(state: slot.connectionState, arabic: vm.isArabic)
                            }
                        }
                    }
                }
            }
            .padding(18)
        }
    }
}

// MARK: - 7. Recordings View

struct RecordingsWorkspaceView: View {
    @ObservedObject var vm: StudioViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(vm.isArabic ? "التسجيلات والتحكم بالبث" : "Recordings & Broadcast Control")
                    .font(.title2.bold())

                StudioCard {
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(vm.isArabic ? "التحكم في البث والتسجيل داخل OBS" : "OBS Output Controls")
                                .font(.headline)
                            Text(vm.obsStudioState != nil
                                 ? "Stream: \(vm.obsStudioState!.streamTimecode) | Rec: \(vm.obsStudioState!.recordTimecode)"
                                 : (vm.isArabic ? "افتح OBS للتحكم بالتسجيل والبث" : "Connect OBS to control recording and streaming"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(vm.obsStudioState?.snapshot.isStreaming == true
                               ? (vm.isArabic ? "إيقاف البث" : "Stop Stream")
                               : (vm.isArabic ? "بدء البث" : "Start Stream")) {
                            vm.toggleObsStream()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(vm.obsStudioState?.snapshot.isStreaming == true ? StudioPalette.programRed : StudioPalette.studioBlue)
                        .disabled(vm.obsStudioState == nil)

                        Button(vm.obsStudioState?.snapshot.isRecording == true
                               ? (vm.isArabic ? "إيقاف التسجيل" : "Stop Recording")
                               : (vm.isArabic ? "بدء التسجيل" : "Start Recording")) {
                            vm.toggleObsRecord()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(vm.obsStudioState?.snapshot.isRecording == true ? StudioPalette.warningAmber : StudioPalette.previewGreen)
                        .disabled(vm.obsStudioState == nil)
                    }
                }

                StudioCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(vm.isArabic ? "سجل عمليات الجلسة الحالية" : "Current Session Output Events")
                            .font(.headline)
                        let outputEvents = vm.eventLog.filter { $0.category == "OBS" || $0.category == "SWITCHER" }
                        if outputEvents.isEmpty {
                            Text(vm.isArabic ? "لا توجد عمليات بث أو تسجيل مسجلة في هذه الجلسة بعد." : "No OBS stream/recording events yet.")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(outputEvents.prefix(25)) { ev in
                                Text("[\(ev.category)] \(ev.message)")
                                    .font(.system(size: 11.5, design: .monospaced))
                            }
                        }
                    }
                }
            }
            .padding(18)
        }
    }
}

// MARK: - 8. Diagnostics View

struct DiagnosticsWorkspaceView: View {
    @ObservedObject var vm: StudioViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text(vm.isArabic ? "تشخيص الأعطال التفصيلي" : "Broadcast System Diagnostics")
                        .font(.title2.bold())
                    Spacer()
                    Button(vm.isArabic ? "إعادة الفحص" : "Re-run Checks") {
                        Task { await vm.runDiagnostics() }
                    }.buttonStyle(.bordered)
                    Button(vm.isArabic ? "تصدير التقرير" : "Export Diagnostics") {
                        vm.exportDiagnosticsReport()
                    }.buttonStyle(.borderedProminent)
                }

                StudioCard {
                    VStack(alignment: .leading, spacing: 8) {
                        diagLine("UDP 9001 Hub", vm.discoveryActive ? "Active" : "Blocked (\(vm.discoveryBindError ?? "-"))")
                        diagLine("SRT Port (\(vm.selectedSlot?.srtPort ?? 9000))", vm.udpPortAvailable ? "Bindable" : "In Use")
                        diagLine("FFmpeg Decoder", FfmpegLocator.resolvePath() ?? "Missing")
                        diagLine("OBS WebSocket (4455)", vm.obsStudioState != nil ? "Connected (v\(vm.obsStudioState!.snapshot.obsVersion))" : (vm.obsLastError ?? "Offline"))
                        diagLine("Virtual Camera (CMIO)", vm.virtualCameraStatus.label(arabic: vm.isArabic))
                        diagLine("macOS Firewall", vm.firewallSummary.isEmpty ? "-" : vm.firewallSummary)
                    }
                }

                if !vm.conflicts.isEmpty {
                    StudioCard(borderColor: StudioPalette.programRed) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(vm.isArabic ? "تعارضات مكتشفة" : "Detected Conflicts").font(.headline).foregroundStyle(StudioPalette.programRed)
                            ForEach(vm.conflicts) { c in
                                Text("• \(c.message)").font(.callout)
                            }
                        }
                    }
                }

                StudioCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(vm.isArabic ? "حالة وتشخيص كل قناة" : "Per-Camera Lifecycle & Decoder Diagnostics")
                            .font(.headline)
                        ForEach(vm.slots) { slot in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("CAM \(slot.slotNumber) — \(slot.customName)").font(.subheadline.bold())
                                    Spacer()
                                    CameraStateBadge(state: slot.connectionState, arabic: vm.isArabic)
                                }
                                Text("SRT: \(slot.diagnostics.srtStatus) | Decoder: \(slot.diagnostics.decoderStatus) | OBS: \(slot.diagnostics.obsSourceStatus)")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                Text("Last Frame: \(slot.diagnostics.lastFrameAt.map { ISO8601DateFormatter().string(from: $0) } ?? "Never") | Last Error: \(slot.diagnostics.lastError ?? "None")")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(slot.diagnostics.lastError == nil ? .secondary : StudioPalette.warningAmber)
                            }
                            .padding(.vertical, 4)
                            if slot.id != vm.slots.last?.id { Divider() }
                        }
                    }
                }
            }
            .padding(18)
        }
    }

    private func diagLine(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.system(size: 12, design: .monospaced))
        }
    }
}

// MARK: - 9. Settings View

struct SettingsWorkspaceView: View {
    @ObservedObject var vm: StudioViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(vm.isArabic ? "إعدادات الاستوديو" : "Studio Settings")
                    .font(.title2.bold())

                StudioCard {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Text(vm.isArabic ? "اللغة (Language)" : "Language").frame(width: 180, alignment: .leading)
                            Picker("", selection: $vm.isArabic) {
                                Text("العربية (RTL)").tag(true)
                                Text("English (LTR)").tag(false)
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 240)
                        }

                        HStack {
                            Text(vm.isArabic ? "المظهر (Theme)" : "Appearance").frame(width: 180, alignment: .leading)
                            Picker("", selection: $vm.themeModeRaw) {
                                Text("Dark Studio").tag(MacThemeMode.dark.rawValue)
                                Text("Light Studio").tag(MacThemeMode.light.rawValue)
                                Text("System").tag(MacThemeMode.system.rawValue)
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 300)
                        }

                        HStack {
                            Text(vm.isArabic ? "التأخير الافتراضي (SRT Latency)" : "Default SRT Latency").frame(width: 180, alignment: .leading)
                            Picker("", selection: $vm.latencyMs) {
                                Text("50 ms").tag(50)
                                Text("120 ms").tag(120)
                                Text("250 ms").tag(250)
                                Text("500 ms").tag(500)
                            }
                            .labelsHidden()
                            .frame(width: 120)
                        }
                    }
                }

                StudioCard {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(vm.isArabic ? "خادم الإشارات السحابي (Production Signaling + TURN)" : "Cloud Production Signaling & TURN Server")
                                .font(.headline)
                            Spacer()
                            Text(vm.pairingManager.turnConfigured ? "TURN Active" : (vm.pairingManager.isUsingCloudBackend ? "Cloud HTTPS" : "Local Mode"))
                                .font(.caption.bold())
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(vm.pairingManager.isUsingCloudBackend ? StudioPalette.previewGreen.opacity(0.22) : StudioPalette.warningAmber.opacity(0.22), in: Capsule())
                        }
                        TextField(vm.isArabic ? "رابط الخادم السحابي (مثال: https://obs-4k-cam-signaling.fly.dev)" : "Cloud URL (e.g. https://obs-4k-cam-signaling.fly.dev)", text: $vm.cloudUrlInput)
                            .textFieldStyle(.roundedBorder)
                        SecureField(vm.isArabic ? "رمز إدارة الاستوديو (STUDIO_ADMIN_TOKEN - يُحفظ في Keychain)" : "Studio Admin Token (stored securely in macOS Keychain)", text: $vm.cloudApiKeyInput)
                            .textFieldStyle(.roundedBorder)
                        HStack(spacing: 10) {
                            Button(vm.isArabic ? "حفظ واتصال" : "Save & Connect") {
                                vm.saveCloudSignalingSettings()
                            }
                            .buttonStyle(.borderedProminent)
                            Button(vm.isArabic ? "مسح / الوضع المحلي" : "Use Local Hub", role: .destructive) {
                                vm.clearCloudSignalingSettings()
                            }
                            if let notice = vm.cloudSettingsNotice {
                                Text(notice)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                StudioCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(vm.isArabic ? "وحدة الكاميرا الافتراضية (CoreMediaIO)" : "CoreMediaIO Virtual Camera Extension")
                            .font(.headline)
                        Text(vm.virtualCameraStatus.label(arabic: vm.isArabic))
                            .font(.callout)
                        Text(vm.isArabic
                             ? "تعرض الكاميرات الافتراضية الأسماء: DirectSRT Camera 1..4 في قائمة Video Capture Device عند توقيع التطبيق بشهادة Apple Developer وتفعيل امتداد النظام."
                             : "Exposes DirectSRT Camera 1..4 inside OBS Video Capture Device once signed with an Apple Developer Team ID and approved in System Settings.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(18)
        }
    }
}

struct AddCameraQrSheet: View {
    @ObservedObject var vm: StudioViewModel

    private var selectedSlot: CameraSlot? {
        vm.slots.first(where: { $0.id == vm.selectedSlotId }) ?? vm.slots.first
    }

    private var qrPayloadString: String {
        guard let sess = vm.activeQrSession else {
            return selectedSlot.map { SrtUrlBuilder.callerUrl(hostIp: vm.selectedIp, port: $0.srtPort) } ?? ""
        }
        return vm.qrTransportMode == .webrtc ? sess.publicPairUrl : sess.srtDeepLink
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(vm.isArabic ? "ربط كاميرا عبر QR" : "Universal QR Camera Connect")
                        .font(.title2.bold())
                    Text(vm.isArabic
                         ? "امسح الرمز بكاميرا الهاتف للاتصال الفوري عبر المتصفح (WebRTC) أو عبر التطبيق الأصلي (SRT)."
                         : "Scan with any phone camera for Instant Web Camera (WebRTC) or Native SRT App.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    vm.showAddCameraSheet = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            Divider()

            HStack(alignment: .top, spacing: 20) {
                // QR Card
                VStack(spacing: 12) {
                    let payload = qrPayloadString
                    if !payload.isEmpty, let qr = QrCodeHelper.renderImage(text: payload, size: 220) {
                        Image(nsImage: qr)
                            .interpolation(.none)
                            .resizable()
                            .frame(width: 220, height: 220)
                            .padding(12)
                            .background(Color.white)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    } else {
                        RoundedRectangle(cornerRadius: 12)
                            .fill(Color.black.opacity(0.25))
                            .frame(width: 244, height: 244)
                            .overlay(ProgressView())
                    }

                    if let sess = vm.activeQrSession {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(sess.phoneConnected ? StudioPalette.previewGreen : StudioPalette.warningAmber)
                                .frame(width: 8, height: 8)
                            Text(sess.phoneConnected
                                 ? (vm.isArabic
                                    ? "الهاتف متصل: \(sess.phoneDeviceName ?? "Phone")"
                                    : "Phone Connected: \(sess.phoneDeviceName ?? "Phone")")
                                 : (vm.isArabic ? "بانتظار مسح الرمز..." : "Waiting for scan..."))
                                .font(.caption.bold())
                        }
                        Text("\(vm.isArabic ? "ينتهي:" : "Expires:") \(sess.expiresAt.formatted(date: .omitted, time: .shortened))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 252)

                // Settings & Status Column
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(vm.isArabic ? "قناة الكاميرا المستهدفة" : "Target Camera Slot")
                            .font(.caption.bold())
                            .foregroundStyle(.secondary)
                        Picker("", selection: Binding(
                            get: { vm.selectedSlotId },
                            set: { newId in
                                vm.selectedSlotId = newId
                                Task { await vm.generateQrPairingSession(forSlotId: newId) }
                            }
                        )) {
                            ForEach(vm.slots) { slot in
                                Text("CAM \(slot.slotNumber) • \(slot.customName) (SRT :\(slot.srtPort))")
                                    .tag(slot.id)
                            }
                        }
                        .labelsHidden()
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text(vm.isArabic ? "وضع الاتصال" : "Connection Mode")
                            .font(.caption.bold())
                            .foregroundStyle(.secondary)
                        Picker("", selection: Binding(
                            get: { vm.qrTransportMode },
                            set: { newMode in
                                vm.qrTransportMode = newMode
                                Task { await vm.generateQrPairingSession(forSlotId: vm.selectedSlotId) }
                            }
                        )) {
                            Text(vm.isArabic ? "ويب فوري بدون تثبيت (WebRTC)" : "Instant Web Camera (WebRTC)").tag(CameraTransportType.webrtc)
                            Text(vm.isArabic ? "التطبيق الأصلي (SRT 4K)" : "Native App (SRT 4K)").tag(CameraTransportType.srt)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }

                    Toggle(isOn: $vm.autoSyncObsOnPair) {
                        Text(vm.isArabic ? "إضافة/تحديث المصدر في OBS تلقائياً عند الاتصال" : "Auto-add/sync source in OBS Studio when paired")
                            .font(.callout)
                    }

                    StudioCard {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Image(systemName: vm.pairingManager.isHubRunning ? "lock.shield.fill" : "exclamationmark.triangle.fill")
                                    .foregroundStyle(vm.pairingManager.isHubRunning ? StudioPalette.previewGreen : StudioPalette.warningAmber)
                                Text(vm.isArabic ? "مركز الإشارات والربط الآمن" : "Universal Signaling Hub")
                                    .font(.caption.bold())
                                Spacer()
                                Text(":\(vm.pairingManager.localPort)")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            Text(vm.pairingManager.tunnelStatusText)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            if let err = vm.qrError ?? vm.pairingManager.hubError {
                                Text(err)
                                    .font(.caption2)
                                    .foregroundStyle(StudioPalette.programRed)
                            }
                        }
                    }

                    if !qrPayloadString.isEmpty {
                        Text(qrPayloadString)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }

                    Spacer()

                    HStack(spacing: 10) {
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(qrPayloadString, forType: .string)
                            vm.qrCopiedLink = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { vm.qrCopiedLink = false }
                        } label: {
                            Label(vm.qrCopiedLink
                                  ? (vm.isArabic ? "تم النسخ" : "Copied")
                                  : (vm.isArabic ? "نسخ الرابط" : "Copy Link"),
                                  systemImage: vm.qrCopiedLink ? "checkmark" : "doc.on.doc")
                        }
                        .disabled(qrPayloadString.isEmpty)

                        Button {
                            Task { await vm.generateQrPairingSession(forSlotId: vm.selectedSlotId) }
                        } label: {
                            Label(vm.isArabic ? "رمز جديد" : "New Token", systemImage: "arrow.clockwise")
                        }

                        Button(role: .destructive) {
                            Task { await vm.revokeActiveQrSession() }
                        } label: {
                            Label(vm.isArabic ? "إلغاء الجلسة" : "Revoke", systemImage: "xmark.shield")
                        }
                        .disabled(vm.activeQrSession == nil)

                        Spacer()

                        Button(vm.isArabic ? "تم" : "Done") {
                            vm.showAddCameraSheet = false
                        }
                        .keyboardShortcut(.defaultAction)
                    }
                }
            }
        }
        .padding(22)
        .frame(width: 680, height: 420)
        .environment(\.layoutDirection, vm.isArabic ? .rightToLeft : .leftToRight)
    }
}
