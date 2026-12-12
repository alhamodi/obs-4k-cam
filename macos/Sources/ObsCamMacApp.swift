import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI

@MainActor
final class MacCompanionViewModel: ObservableObject {
    @Published var interfaces: [MacNetworkInterface] = []
    @Published var selectedIp: String = ""
    @Published var srtPort: Int = 9000 {
        didSet {
            responder.srtPort = srtPort
        }
    }
    @Published var latencyMs: Int = 50
    @Published var obsWsPassword: String = ""
    @Published var lastClientPing: String = "بانتظار بحث الجوال…"
    @Published var obsStatusMessage: String = ""
    @Published var isUpdatingObs: Bool = false

    private let responder = UdpDiscoveryResponder()
    private var timer: Timer?

    init() {
        refreshInterfaces()
        responder.srtPort = srtPort
        responder.onClientPing = { [weak self] senderIp in
            Task { @MainActor in
                let formatter = DateFormatter()
                formatter.dateFormat = "HH:mm:ss"
                self?.lastClientPing = "تم الرد على \(senderIp) الساعة \(formatter.string(from: Date()))"
            }
        }
        responder.start()

        timer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshInterfaces()
            }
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
        "srt://0.0.0.0:\(srtPort)?mode=listener&latency=\(latencyMs * 1000)"
    }

    var phoneSrtUrl: String {
        let ip = selectedIp.isEmpty ? "IP_الماك" : selectedIp
        return "srt://\(ip):\(srtPort)"
    }

    func copyListenerUrl() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(obsListenerUrl, forType: .string)
        obsStatusMessage = "تم نسخ رابط OBS إلى الحافظة"
    }

    func configureObsSource() {
        isUpdatingObs = true
        obsStatusMessage = "جاري الاتصال بـ OBS…"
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
                self.obsStatusMessage = "✅ \(message)"
            } catch {
                self.obsStatusMessage = "⚠️ \(error.localizedDescription)"
            }
            self.isUpdatingObs = false
        }
    }
}

struct ContentView: View {
    @StateObject private var vm = MacCompanionViewModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("OBS 4K Cam — مستقبل الماك")
                        .font(.title2.bold())
                    Text("البحث التلقائي للجوالات نشط على UDP 9001 (بدون إنترنت)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Circle()
                    .fill(Color.green)
                    .frame(width: 10, height: 10)
            }

            Divider()

            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("عنوان IP الماك على الشبكة / الهوتسبوت")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if vm.interfaces.isEmpty {
                        Text("غير متصل بواي فاي أو هوتسبوت")
                            .foregroundStyle(.orange)
                    } else {
                        Picker("الشبكة", selection: $vm.selectedIp) {
                            ForEach(vm.interfaces) { iface in
                                Text("\(iface.ip)  (\(iface.name))").tag(iface.ip)
                            }
                        }
                        .labelsHidden()
                    }

                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("منفذ SRT")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            TextField("9000", value: $vm.srtPort, format: .number)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 90)
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("التأخير (ms)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Picker("", selection: $vm.latencyMs) {
                                Text("50 ms").tag(50)
                                Text("120 ms").tag(120)
                                Text("250 ms").tag(250)
                            }
                            .labelsHidden()
                            .frame(width: 100)
                        }
                    }

                    Text("حالة الجوالات: \(vm.lastClientPing)")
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

            VStack(alignment: .leading, spacing: 8) {
                Text("ربط OBS تلقائياً (Media Source: \(ObsWebSocketClient.defaultInputName))")
                    .font(.subheadline.bold())

                HStack(spacing: 8) {
                    SecureField("كلمة مرور OBS WebSocket (اتركها فارغة إن لم توجد)", text: $vm.obsWsPassword)
                        .textFieldStyle(.roundedBorder)

                    Button {
                        vm.configureObsSource()
                    } label: {
                        Text(vm.isUpdatingObs ? "جاري التحديث…" : "إضافة / تحديث في OBS")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(vm.isUpdatingObs)
                }

                HStack {
                    Text(vm.obsListenerUrl)
                        .font(.system(size: 11, design: .monospaced))
                        .padding(6)
                        .background(Color.black.opacity(0.2))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .textSelection(.enabled)

                    Button("نسخ رابط OBS") {
                        vm.copyListenerUrl()
                    }
                }

                if !vm.obsStatusMessage.isEmpty {
                    Text(vm.obsStatusMessage)
                        .font(.caption)
                        .foregroundStyle(.primary)
                }
            }

            Divider()

            Text("نصيحة 4K بدون تقطيع: اجعل الهوتسبوت على تردد 5 GHz، واسمح لـ OBS بالاتصال إذا ظهر تنبيه جدار الحماية.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(18)
        .frame(width: 540)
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
                .environment(\.layoutDirection, .rightToLeft)
                .preferredColorScheme(.dark)
        }
        .windowResizability(.contentSize)
    }
}
