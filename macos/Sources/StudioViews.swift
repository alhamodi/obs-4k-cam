import AppKit
import Charts
import CoreImage.CIFilterBuiltins
import SwiftUI

struct StudioHeaderBar: View {
    @ObservedObject var vm: MacCompanionViewModel

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text("OBS 4K Cam v3.0")
                        .font(.title3.bold())
                    Text(vm.isArabic ? "استوديو الإنتاج متعدد الكاميرات" : "Multi-Camera Production Studio")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 10) {
                    Label(
                        vm.discoveryActive ? "UDP 9001 ON" : "UDP 9001 ERR",
                        systemImage: vm.discoveryActive ? "antenna.radiowaves.left.and.right" : "exclamationmark.triangle"
                    )
                    .font(.caption)
                    .foregroundStyle(vm.discoveryActive ? .green : .orange)

                    Text("•")
                        .foregroundStyle(.secondary)

                    Text("\(vm.connectedSlotsCount)/\(vm.slots.count) \(vm.isArabic ? "كاميرات متصلة" : "Cameras Online")")
                        .font(.caption.bold())
                        .foregroundStyle(vm.connectedSlotsCount > 0 ? .green : .secondary)

                    if !vm.conflicts.isEmpty {
                        Text("• ⚠ \(vm.conflicts.count) \(vm.isArabic ? "تعارض منافذ" : "Port Conflict")")
                            .font(.caption.bold())
                            .foregroundStyle(.red)
                    }
                }
            }

            Spacer()

            Picker("", selection: $vm.wallLayout) {
                Text("2×2").tag(VideoWallLayout.grid2x2)
                Text("3×3").tag(VideoWallLayout.grid3x3)
                Text("Solo").tag(VideoWallLayout.solo)
            }
            .pickerStyle(.segmented)
            .frame(width: 150)

            Picker("", selection: $vm.themeModeRaw) {
                Text("Dark").tag(MacThemeMode.dark.rawValue)
                Text("Light").tag(MacThemeMode.light.rawValue)
            }
            .pickerStyle(.segmented)
            .frame(width: 106)

            Button(vm.isArabic ? "EN" : "عربي") {
                vm.isArabic.toggle()
            }
            .buttonStyle(.bordered)
        }
    }
}

struct ObsBroadcastStrip: View {
    @ObservedObject var vm: MacCompanionViewModel

    var body: some View {
        HStack(spacing: 10) {
            TallyPillView(tally: vm.overallTallyState)

            if let state = vm.studioState {
                Label("OBS \(state.snapshot.obsVersion)", systemImage: "checkmark.circle.fill")
                    .font(.caption.bold())
                    .foregroundStyle(.green)

                Divider().frame(height: 16)

                Text("PRV: \(state.snapshot.previewScene ?? "-")")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(.green)
                    .lineLimit(1)

                Text("PGM: \(state.snapshot.activeScene)")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(.red)
                    .lineLimit(1)

                Spacer()

                Toggle(isOn: Binding(
                    get: { state.studioModeEnabled },
                    set: { vm.setObsStudioMode($0) }
                )) {
                    Text(vm.isArabic ? "وضع المخرج" : "Studio Mode")
                        .font(.caption)
                }
                .toggleStyle(.switch)
                .controlSize(.small)

                Button(state.snapshot.isStreaming
                       ? (vm.isArabic ? "إيقاف البث \(state.streamTimecode)" : "Stop \(state.streamTimecode)")
                       : (vm.isArabic ? "بدء البث" : "Go Live")) {
                    vm.toggleObsStream()
                }
                .buttonStyle(.borderedProminent)
                .tint(state.snapshot.isStreaming ? .red : .accentColor)
                .controlSize(.small)

                Button(state.snapshot.isRecording
                       ? (vm.isArabic ? "إيقاف التسجيل \(state.recordTimecode)" : "Stop Rec \(state.recordTimecode)")
                       : (vm.isArabic ? "تسجيل" : "Record")) {
                    vm.toggleObsRecord()
                }
                .buttonStyle(.bordered)
                .tint(state.snapshot.isRecording ? .orange : .primary)
                .controlSize(.small)
            } else {
                Label(vm.isArabic ? "OBS WebSocket غير متصل (4455)" : "OBS WebSocket Offline (4455)", systemImage: "xmark.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if let err = vm.lastObsError, !err.isEmpty {
                    Text("— \(err)")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                }

                Spacer()

                Button(vm.isArabic ? "اتصال بـ OBS" : "Connect OBS") {
                    Task { await vm.runDiagnostics() }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.24))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

struct VideoWallView: View {
    @ObservedObject var vm: MacCompanionViewModel
    @ObservedObject var previewManager: SrtVideoPreviewManager

    private var visibleSlots: [CameraSlot] {
        switch vm.wallLayout {
        case .grid2x2:
            return Array(vm.slots.prefix(4))
        case .grid3x3:
            return vm.slots
        case .solo:
            if let selected = vm.selectedSlot {
                return [selected]
            }
            return vm.slots.first.map { [$0] } ?? []
        }
    }

    private var columns: [GridItem] {
        let count: Int = switch vm.wallLayout {
        case .solo: 1
        case .grid2x2: 2
        case .grid3x3: 3
        }
        return Array(repeating: GridItem(.flexible(), spacing: 10), count: count)
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: 10) {
            ForEach(visibleSlots) { slot in
                CameraTileView(
                    slot: slot,
                    isSelected: slot.id == vm.selectedSlotId,
                    image: previewManager.liveFrames[slot.id],
                    measuredDecoderFps: previewManager.measuredFpsBySlot[slot.id],
                    decoderError: previewManager.decoderErrors[slot.id],
                    isArabic: vm.isArabic,
                    obsConnected: vm.studioState != nil,
                    onSelect: { vm.selectedSlotId = slot.id },
                    onPreview: { vm.sendSlotToPreview(slot) },
                    onProgram: { vm.cutToSlot(slot) }
                )
            }
        }
    }
}

struct CameraTileView: View {
    let slot: CameraSlot
    let isSelected: Bool
    let image: NSImage?
    let measuredDecoderFps: Double?
    let decoderError: String?
    let isArabic: Bool
    let obsConnected: Bool
    let onSelect: () -> Void
    let onPreview: () -> Void
    let onProgram: () -> Void

    private var borderColor: Color {
        switch slot.tally {
        case .program: return .red
        case .preview: return .green
        case .none: return isSelected ? .accentColor : .white.opacity(0.14)
        }
    }

    private var borderWidth: CGFloat {
        slot.tally == .none ? (isSelected ? 2.5 : 1) : 3.5
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.black.opacity(0.78))

                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                } else {
                    VStack(spacing: 4) {
                        Image(systemName: slot.isConnected ? "video.fill" : "video.slash")
                            .font(.title3)
                            .foregroundStyle(slot.isConnected ? .white.opacity(0.75) : .gray)
                        Text(noSignalCaption)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 8)
                    }
                }

                VStack {
                    HStack {
                        Text("CAM \(slot.slotNumber) • \(slot.customName)")
                            .font(.system(size: 11, weight: .bold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(.black.opacity(0.72), in: Capsule())
                            .foregroundStyle(.white)
                        Spacer()
                        TallyPillView(tally: slot.tally)
                    }
                    Spacer()
                    HStack {
                        if let dev = slot.device {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(qualityColor(dev.quality))
                                    .frame(width: 7, height: 7)
                                Text("\(dev.resolution)@\(dev.fps) • \(String(format: "%.1f", dev.mbps))M • \(dev.batteryPct)% • \(Int(dev.tempC))°C")
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundStyle(.white)
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.black.opacity(0.68), in: Capsule())
                        } else {
                            Text("SRT :\(slot.srtPort) • \(slot.previewMode == .directSrt ? "DirectSRT" : "OBS")")
                                .font(.system(size: 9.5, design: .monospaced))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(.black.opacity(0.58), in: Capsule())
                                .foregroundStyle(.white.opacity(0.75))
                        }
                        Spacer()
                        if let fps = measuredDecoderFps, fps > 0.1 {
                            Text(String(format: "%.0ffps", fps))
                                .font(.system(size: 9.5, design: .monospaced))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(.blue.opacity(0.7), in: Capsule())
                                .foregroundStyle(.white)
                        }
                    }
                }
                .padding(7)
            }
            .aspectRatio(16.0 / 9.0, contentMode: .fit)

            HStack(spacing: 6) {
                AudioMeterMiniBar(db: slot.audio.liveLevelDb, muted: slot.audio.isMuted || (slot.device?.audioMuted ?? false), dropout: slot.audio.dropoutDetected)
                Spacer()
                Button("PRV") { onPreview() }
                    .buttonStyle(.bordered)
                    .tint(.green)
                    .controlSize(.mini)
                    .disabled(!obsConnected)
                Button("PGM") { onProgram() }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .controlSize(.mini)
                    .disabled(!obsConnected)
            }
        }
        .padding(7)
        .background(Color.black.opacity(0.28))
        .clipShape(RoundedRectangle(cornerRadius: 11))
        .overlay(
            RoundedRectangle(cornerRadius: 11)
                .stroke(borderColor, lineWidth: borderWidth)
        )
        .contentShape(Rectangle())
        .onTapGesture { onSelect() }
    }

    private var noSignalCaption: String {
        if let err = decoderError, !err.isEmpty {
            return err
        }
        if slot.isConnected {
            return slot.previewMode == .obsLiveFrame && !obsConnected
                ? (isArabic ? "متصل — فعّل OBS للمعاينة أو اختر DirectSRT" : "Online — Connect OBS or switch to DirectSRT")
                : (isArabic ? "بانتظار إطارات الفيديو…" : "Waiting for video frames…")
        }
        return isArabic ? "لا توجد إشارة فيديو (منفذ \(slot.srtPort))" : "NO SIGNAL (Port \(slot.srtPort))"
    }
}

struct ProductionSwitcherBar: View {
    @ObservedObject var vm: MacCompanionViewModel
    private var obsConnected: Bool { vm.studioState != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(vm.isArabic ? "لوحة المخرج (OBS Production Switcher)" : "Director Switcher (OBS Source of Truth)")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)

                Spacer()

                if let state = vm.studioState {
                    Picker("", selection: $vm.selectedTransitionName) {
                        ForEach(state.transitions.isEmpty ? ["Cut", "Fade"] : state.transitions, id: \.self) { t in
                            Text(t).tag(t)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 110)

                    HStack(spacing: 4) {
                        Text("\(vm.transitionDurationMs)ms")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                        Stepper("", value: $vm.transitionDurationMs, in: 50...2000, step: 50)
                            .labelsHidden()
                    }
                }

                Button(vm.isArabic ? "تجهيز مشاهد OBS" : "Provision OBS Scenes") {
                    vm.provisionAllCameraScenes()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!obsConnected)
            }

            HStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(vm.slots) { slot in
                            Button {
                                vm.sendSlotToPreview(slot)
                            } label: {
                                VStack(spacing: 2) {
                                    Text("CAM \(slot.slotNumber)")
                                        .font(.system(size: 11, weight: .bold))
                                    Text(slot.customName)
                                        .font(.system(size: 9))
                                        .lineLimit(1)
                                }
                                .frame(minWidth: 66)
                                .padding(.vertical, 5)
                                .padding(.horizontal, 6)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(slotTint(slot.tally))
                            .disabled(!obsConnected)
                            .keyboardShortcut(KeyEquivalent(Character("\(min(9, max(1, slot.slotNumber)))")), modifiers: .command)
                        }
                    }
                }

                Spacer()

                Button {
                    vm.performCut()
                } label: {
                    Text(vm.isArabic ? "قطع CUT" : "CUT")
                        .font(.system(size: 13, weight: .black))
                        .frame(width: 82, height: 34)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(!obsConnected)
                .keyboardShortcut(.return, modifiers: .command)

                Button {
                    vm.performTransition()
                } label: {
                    Text(vm.isArabic ? "انتقال AUTO" : "TRANSITION")
                        .font(.system(size: 12, weight: .black))
                        .frame(width: 102, height: 34)
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .disabled(!obsConnected)
                .keyboardShortcut("t", modifiers: .command)
            }
        }
        .padding(10)
        .background(Color.black.opacity(0.24))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func slotTint(_ tally: TallyState) -> Color {
        switch tally {
        case .program: return .red
        case .preview: return .green
        case .none: return .gray.opacity(0.45)
        }
    }
}

struct CameraManagerDockView: View {
    @ObservedObject var vm: MacCompanionViewModel

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(vm.isArabic ? "قنوات الكاميرات (4–8)" : "Camera Slots (4–8)")
                        .font(.subheadline.bold())
                    Spacer()
                    Button("+ \(vm.isArabic ? "إضافة كاميرا" : "Add Slot")") {
                        vm.addCameraSlot()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(vm.slots.count >= CameraRegistryEngine.maxSlots)

                    Button("- \(vm.isArabic ? "إزالة" : "Remove")") {
                        vm.removeLastCameraSlot()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(vm.slots.count <= CameraRegistryEngine.minSlots)
                }

                List(vm.slots, selection: Binding(
                    get: { vm.selectedSlotId },
                    set: { if let id = $0 { vm.selectedSlotId = id } }
                )) { slot in
                    HStack(spacing: 8) {
                        Circle()
                            .fill(slot.isConnected ? Color.green : Color.gray.opacity(0.4))
                            .frame(width: 8, height: 8)
                        Text("CAM \(slot.slotNumber)")
                            .font(.caption.bold())
                        Text(slot.customName)
                            .font(.caption)
                            .lineLimit(1)
                        Spacer()
                        Text(":\(slot.srtPort)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                        TallyPillView(tally: slot.tally)
                    }
                    .tag(slot.id)
                }
                .listStyle(.inset)
                .frame(height: 195)
            }
            .frame(width: 340)

            if let idx = vm.slots.firstIndex(where: { $0.id == vm.selectedSlotId }) {
                SelectedCameraInspector(vm: vm, slotIndex: idx)
            }
        }
    }
}

struct SelectedCameraInspector: View {
    @ObservedObject var vm: MacCompanionViewModel
    let slotIndex: Int

    var body: some View {
        let slot = vm.slots[slotIndex]
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("CAM \(slot.slotNumber) — \(slot.customName)")
                    .font(.subheadline.bold())
                Spacer()
                if let dev = slot.device {
                    Text("\(dev.platform) • \(dev.ip) • \(dev.state)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.green)
                } else {
                    Text(vm.isArabic ? "غير متصل" : "Disconnected")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 8) {
                TextField(vm.isArabic ? "اسم الكاميرا" : "Camera Name", text: Binding(
                    get: { vm.slots[slotIndex].customName },
                    set: { vm.slots[slotIndex].customName = $0 }
                ))
                .textFieldStyle(.roundedBorder)

                TextField("9000", value: Binding(
                    get: { vm.slots[slotIndex].srtPort },
                    set: { vm.slots[slotIndex].srtPort = $0; vm.syncResponderPortIfSlot1() }
                ), format: .number)
                .textFieldStyle(.roundedBorder)
                .frame(width: 74)

                Picker("", selection: Binding(
                    get: { vm.slots[slotIndex].previewMode },
                    set: { mode in
                        vm.slots[slotIndex].previewMode = mode
                        vm.applyPreviewMode(forSlotAt: slotIndex)
                    }
                )) {
                    Text("OBS Live").tag(PreviewPipelineMode.obsLiveFrame)
                    Text("Direct SRT").tag(PreviewPipelineMode.directSrt)
                }
                .labelsHidden()
                .frame(width: 112)

                Button(vm.isArabic ? "ربط OBS" : "Upsert OBS") {
                    vm.configureObsSource(slot: vm.slots[slotIndex])
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }

            // Camera Operator Remote Control Strip
            HStack(spacing: 6) {
                Text(vm.isArabic ? "تحكم عن بُعد (Operator):" : "Operator Remote:")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Button(vm.isArabic ? "إرسال الاسم" : "Push Name") {
                    vm.sendRemoteCommand(to: slot, payload: RemoteCommandBuilder.rename(slot.customName))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(slot.assignedDeviceId == nil)

                Button("4K30") {
                    vm.sendRemoteCommand(to: slot, payload: RemoteCommandBuilder.setVideo(resolution: "4K", fps: 30, bitrateMbps: 16, codec: "HEVC"))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(slot.assignedDeviceId == nil)

                Button("1080p60") {
                    vm.sendRemoteCommand(to: slot, payload: RemoteCommandBuilder.setVideo(resolution: "1080p", fps: 60, bitrateMbps: 12, codec: "HEVC"))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(slot.assignedDeviceId == nil)

                Button("1080p30") {
                    vm.sendRemoteCommand(to: slot, payload: RemoteCommandBuilder.setVideo(resolution: "1080p", fps: 30, bitrateMbps: 8, codec: "HEVC"))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(slot.assignedDeviceId == nil)

                Spacer()

                Button(vm.isArabic ? "بدء البث" : "Start") {
                    vm.sendRemoteCommand(to: slot, payload: RemoteCommandBuilder.startStream())
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .controlSize(.mini)
                .disabled(slot.assignedDeviceId == nil)

                Button(vm.isArabic ? "إيقاف" : "Stop") {
                    vm.sendRemoteCommand(to: slot, payload: RemoteCommandBuilder.stopStream())
                }
                .buttonStyle(.bordered)
                .tint(.red)
                .controlSize(.mini)
                .disabled(slot.assignedDeviceId == nil)

                Button(vm.isArabic ? "إعادة ربط" : "Reconnect") {
                    vm.sendRemoteCommand(to: slot, payload: RemoteCommandBuilder.reconnect())
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(slot.assignedDeviceId == nil)
            }

            // Live Bitrate & RTT Chart (real heartbeat telemetry)
            GroupBox(vm.isArabic ? "الرسم البياني المباشر (Mbps / RTT)" : "Live Telemetry Chart (Mbps / RTT)") {
                if slot.telemetryHistory.isEmpty {
                    Text(vm.isArabic ? "بانتظار حزم Telemetry الحية من الهاتف…" : "Waiting for live telemetry from device…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 82)
                } else {
                    Chart(slot.telemetryHistory) { point in
                        LineMark(
                            x: .value("Time", point.timestamp),
                            y: .value("Mbps", point.mbps)
                        )
                        .foregroundStyle(Color.cyan)
                        AreaMark(
                            x: .value("Time", point.timestamp),
                            y: .value("Mbps", point.mbps)
                        )
                        .foregroundStyle(Color.cyan.opacity(0.18))
                    }
                    .frame(height: 82)
                }
            }
        }
        .padding(10)
        .background(Color.black.opacity(0.18))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .frame(maxWidth: .infinity)
    }
}

struct AudioMixerView: View {
    @ObservedObject var vm: MacCompanionViewModel

    var body: some View {
        ScrollView(.horizontal, showsIndicators: true) {
            HStack(spacing: 10) {
                ForEach(vm.slots.indices, id: \.self) { idx in
                    let slot = vm.slots[idx]
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            Text("CAM \(slot.slotNumber)")
                                .font(.caption.bold())
                            Spacer()
                            if slot.audio.dropoutDetected {
                                Text("SILENCE!")
                                    .font(.system(size: 9, weight: .black))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(Color.orange)
                                    .foregroundStyle(.black)
                                    .clipShape(Capsule())
                            }
                        }
                        Text(slot.customName)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)

                        AudioMeterMiniBar(
                            db: slot.audio.liveLevelDb,
                            muted: slot.audio.isMuted || (slot.device?.audioMuted ?? false),
                            dropout: slot.audio.dropoutDetected
                        )

                        Text(String(format: "OBS Gain: %.1f dB", slot.audio.volumeDb))
                            .font(.system(size: 10, design: .monospaced))

                        Slider(
                            value: Binding(
                                get: { vm.slots[idx].audio.volumeDb },
                                set: { vm.slots[idx].audio.volumeDb = $0 }
                            ),
                            in: -60...0,
                            onEditingChanged: { editing in
                                if !editing {
                                    vm.applyObsVolume(slotIndex: idx)
                                }
                            }
                        )
                        .disabled(vm.studioState == nil)

                        HStack(spacing: 6) {
                            Button(slot.audio.isMuted ? "Unmute OBS" : "Mute OBS") {
                                vm.toggleObsMute(slotIndex: idx)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(slot.audio.isMuted ? .red : .gray)
                            .controlSize(.mini)
                            .disabled(vm.studioState == nil)

                            Button((slot.device?.audioMuted ?? false) ? "Mic ON" : "Mute Mic") {
                                let targetMute = !(slot.device?.audioMuted ?? false)
                                vm.sendRemoteCommand(to: slot, payload: RemoteCommandBuilder.setMute(targetMute))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .disabled(slot.assignedDeviceId == nil)
                        }

                        HStack(spacing: 4) {
                            Text("Sync: \(slot.audio.syncOffsetMs)ms")
                                .font(.system(size: 10, design: .monospaced))
                            Stepper("", value: Binding(
                                get: { vm.slots[idx].audio.syncOffsetMs },
                                set: { val in
                                    vm.slots[idx].audio.syncOffsetMs = val
                                    vm.applyObsSyncOffset(slotIndex: idx)
                                }
                            ), in: -500...500, step: 10)
                            .labelsHidden()
                            .disabled(vm.studioState == nil)
                        }
                    }
                    .padding(10)
                    .frame(width: 196)
                    .background(Color.black.opacity(0.22))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }
            }
            .padding(.vertical, 4)
        }
    }
}

struct TallyPillView: View {
    let tally: TallyState

    var body: some View {
        let color: Color = switch tally {
        case .program: .red
        case .preview: .green
        case .none: .gray.opacity(0.45)
        }
        let text: String = switch tally {
        case .program: "ON AIR"
        case .preview: "PREVIEW"
        case .none: "IDLE"
        }
        Text(text)
            .font(.system(size: 9.5, weight: .black))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(color)
            .foregroundStyle(.white)
            .clipShape(Capsule())
    }
}

struct AudioMeterMiniBar: View {
    let db: Int
    let muted: Bool
    let dropout: Bool

    private var levelFraction: Double {
        if muted { return 0.0 }
        return min(1.0, max(0.0, Double(db + 60) / 60.0))
    }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: muted ? "mic.slash.fill" : "mic.fill")
                .font(.system(size: 9))
                .foregroundStyle(muted ? .red : (dropout ? .orange : .green))
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3).fill(Color.white.opacity(0.12))
                    RoundedRectangle(cornerRadius: 3)
                        .fill(muted ? Color.red.opacity(0.4) : (levelFraction > 0.8 ? Color.orange : Color.green))
                        .frame(width: geo.size.width * levelFraction)
                }
            }
            .frame(width: 66, height: 6)
            Text(muted ? "MUTE" : "\(db)dB")
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(.secondary)
        }
    }
}

func qualityColor(_ quality: String) -> Color {
    switch quality.uppercased() {
    case "EXCELLENT": return .green
    case "GOOD": return .mint
    case "FAIR": return .orange
    case "POOR": return .red
    default: return .gray
    }
}

func makeQrImage(text: String) -> NSImage? {
    let context = CIContext()
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data(text.utf8)
    guard let output = filter.outputImage else { return nil }
    let scaled = output.transformed(by: CGAffineTransform(scaleX: 6, y: 6))
    guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
    return NSImage(cgImage: cgImage, size: NSSize(width: 112, height: 112))
}
