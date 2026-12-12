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
    @State private var isDimmed = false
    @State private var savedBrightness: CGFloat = UIScreen.main.brightness

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            CameraPreviewRepresentable(view: manager.previewView)
                .ignoresSafeArea()

            VStack {
                HStack {
                    statusPill
                    Spacer()
                }
                Spacer()
            }
            .padding(18)

            HStack {
                Spacer()
                controlRail
            }
            .padding(.trailing, 18)

            if showSettings {
                settingsOverlay
            }

            if isDimmed {
                dimmerOverlay
            }
        }
        .statusBarHidden(true)
        .task {
            UIApplication.shared.isIdleTimerDisabled = true
            await manager.setupCamera()
        }
    }

    private var statusPill: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(statusColor)
                .frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 2) {
                Text(manager.statusMessage)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                Text(manager.statsLine)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.72))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 20))
        .overlay(
            RoundedRectangle(cornerRadius: 20)
                .stroke(.white.opacity(0.18), lineWidth: 1)
        )
    }

    private var statusColor: Color {
        if manager.isStreaming { return .red }
        if manager.isConnecting { return .orange }
        if manager.isError { return .red }
        return .gray
    }

    private var controlRail: some View {
        VStack(spacing: 12) {
            circleIconButton("magnifyingglass") {
                Task { await manager.discoverObs(autoStart: false) }
            }

            circleIconButton("camera.rotate") {
                Task { await manager.switchCamera() }
            }

            Button {
                Task { await manager.toggleStreaming() }
            } label: {
                Text(manager.isStreaming || manager.isConnecting ? "إيقاف" : "بدء")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 70, height: 70)
                    .background(manager.isStreaming || manager.isConnecting ? Color.red : Color.green, in: Circle())
                    .overlay(Circle().stroke(.white, lineWidth: 3))
            }

            circleIconButton(manager.isTorchOn ? "bolt.fill" : "bolt") {
                Task { await manager.toggleTorch() }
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
    }

    private func circleIconButton(_ systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(.black.opacity(0.65), in: Circle())
                .overlay(Circle().stroke(.white.opacity(0.18), lineWidth: 1))
        }
    }

    private var settingsOverlay: some View {
        ZStack {
            Color.black.opacity(0.6)
                .ignoresSafeArea()
                .onTapGesture { showSettings = false }

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("إعدادات البث (SRT)")
                        .font(.headline)
                        .foregroundStyle(.white)

                    HStack(spacing: 8) {
                        TextField("IP الماك", text: $manager.hostIp)
                            .textFieldStyle(.roundedBorder)
                            .keyboardType(.decimalPad)
                        TextField("Port", value: $manager.port, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .keyboardType(.numberPad)
                            .frame(width: 90)
                    }

                    pickerRow("الدقة") {
                        Picker("الدقة", selection: $manager.resolutionRaw) {
                            ForEach(StreamResolution.allCases) { res in
                                Text(res.rawValue).tag(res.rawValue)
                            }
                        }
                        .pickerStyle(.segmented)
                    }

                    pickerRow("الإطارات") {
                        Picker("الإطارات", selection: $manager.fps) {
                            Text("30 fps").tag(30)
                            Text("60 fps").tag(60)
                        }
                        .pickerStyle(.segmented)
                    }

                    pickerRow("الترميز") {
                        Picker("الترميز", selection: $manager.codecRaw) {
                            ForEach(StreamCodecOption.allCases) { c in
                                Text(c.displayName).tag(c.rawValue)
                            }
                        }
                        .pickerStyle(.segmented)
                    }

                    pickerRow("الجودة (Mbps)") {
                        Picker("الجودة", selection: $manager.bitrateMbps) {
                            Text("8M").tag(8)
                            Text("12M").tag(12)
                            Text("16M").tag(16)
                            Text("24M").tag(24)
                        }
                        .pickerStyle(.segmented)
                    }

                    pickerRow("التأخير (ms)") {
                        Picker("التأخير", selection: $manager.latencyMs) {
                            Text("50 ms").tag(50)
                            Text("120 ms").tag(120)
                            Text("250 ms").tag(250)
                        }
                        .pickerStyle(.segmented)
                    }

                    Toggle("بث الصوت مع الفيديو", isOn: $manager.audioEnabled)
                        .foregroundStyle(.white)

                    Text("في OBS → Media Source:\nsrt://0.0.0.0:\(manager.port)?mode=listener&latency=\(manager.latencyMs * 1000)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.75))
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))

                    HStack {
                        Spacer()
                        Button("تم") {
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
            .frame(maxWidth: 460, maxHeight: 340)
            .background(Color(red: 0.08, green: 0.1, blue: 0.14), in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(0.18), lineWidth: 1))
        }
    }

    private func pickerRow<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.7))
            content()
        }
    }

    private var dimmerOverlay: some View {
        ZStack {
            Color.black.opacity(0.97).ignoresSafeArea()
            Text("الوضع الليلي لتوفير البطارية وتقليل الحرارة\nاضغط مرتين لإظهار الشاشة")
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
