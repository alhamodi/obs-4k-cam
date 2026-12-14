import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI

enum StudioSection: String, CaseIterable, Identifiable {
    case dashboard
    case cameras
    case studio
    case obsControl
    case audioMixer
    case networkMonitor
    case recordings
    case diagnostics
    case settings

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .dashboard: return "square.grid.2x2"
        case .cameras: return "video.badge.plus"
        case .studio: return "rectangle.split.2x2"
        case .obsControl: return "dot.radiowaves.left.and.right"
        case .audioMixer: return "slider.vertical.3"
        case .networkMonitor: return "waveform.path.ecg"
        case .recordings: return "record.circle"
        case .diagnostics: return "stethoscope"
        case .settings: return "gearshape"
        }
    }

    func title(arabic: Bool) -> String {
        switch self {
        case .dashboard: return arabic ? "الرئيسية" : "Dashboard"
        case .cameras: return arabic ? "إدارة الكاميرات" : "Cameras"
        case .studio: return arabic ? "استوديو الإنتاج" : "Production Studio"
        case .obsControl: return arabic ? "تحكم OBS" : "OBS Control"
        case .audioMixer: return arabic ? "خلاط الصوت" : "Audio Mixer"
        case .networkMonitor: return arabic ? "مراقبة الشبكة" : "Network Monitor"
        case .recordings: return arabic ? "التسجيلات" : "Recordings"
        case .diagnostics: return arabic ? "التشخيص" : "Diagnostics"
        case .settings: return arabic ? "الإعدادات" : "Settings"
        }
    }
}

enum StudioWallMode: String, CaseIterable, Identifiable {
    case two = "2"
    case four = "4"
    case six = "6"
    case eight = "8"
    case solo = "Solo"

    var id: String { rawValue }

    var maxVisible: Int {
        switch self {
        case .solo: return 1
        case .two: return 2
        case .four: return 4
        case .six: return 6
        case .eight: return 8
        }
    }

    var columnCount: Int {
        switch self {
        case .solo: return 1
        case .two, .four: return 2
        case .six: return 3
        case .eight: return 4
        }
    }
}

enum StudioPalette {
    static let programRed = Color(red: 0.86, green: 0.16, blue: 0.16)
    static let previewGreen = Color(red: 0.11, green: 0.67, blue: 0.34)
    static let studioBlue = Color(red: 0.18, green: 0.49, blue: 0.96)
    static let warningAmber = Color(red: 0.92, green: 0.58, blue: 0.10)
    static let decodingCyan = Color(red: 0.08, green: 0.68, blue: 0.80)

    static func cardFill(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.055) : Color.black.opacity(0.035)
    }

    static func cardBorder(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.10)
    }

    static func statusColor(for state: CameraConnectionState) -> Color {
        switch state {
        case .live: return previewGreen
        case .decoding, .receiving: return decodingCyan
        case .connected, .connecting, .discovered: return studioBlue
        case .reconnecting: return warningAmber
        case .error: return programRed
        case .disconnected: return Color.gray
        }
    }

    static func qualityColor(_ quality: String) -> Color {
        switch quality.uppercased() {
        case "EXCELLENT": return previewGreen
        case "GOOD": return decodingCyan
        case "FAIR": return warningAmber
        case "POOR": return programRed
        default: return .gray
        }
    }
}

struct StudioCard<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    let borderColor: Color?
    let borderWidth: CGFloat
    let content: Content

    init(
        borderColor: Color? = nil,
        borderWidth: CGFloat = 1,
        @ViewBuilder content: () -> Content
    ) {
        self.borderColor = borderColor
        self.borderWidth = borderWidth
        self.content = content()
    }

    var body: some View {
        content
            .padding(14)
            .background(StudioPalette.cardFill(for: scheme), in: RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(borderColor ?? StudioPalette.cardBorder(for: scheme), lineWidth: borderWidth)
            )
    }
}

struct CameraStateBadge: View {
    let state: CameraConnectionState
    let arabic: Bool

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(StudioPalette.statusColor(for: state))
                .frame(width: 7, height: 7)
            Text(state.label(arabic: arabic))
                .font(.system(size: 10.5, weight: .semibold))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(StudioPalette.statusColor(for: state).opacity(0.16), in: Capsule())
        .foregroundStyle(StudioPalette.statusColor(for: state))
    }
}

struct TallyBadgeView: View {
    let tally: TallyState
    let arabic: Bool

    var body: some View {
        let bg: Color = switch tally {
        case .program: StudioPalette.programRed
        case .preview: StudioPalette.previewGreen
        case .none: Color.gray.opacity(0.32)
        }
        let label: String = switch tally {
        case .program: arabic ? "على الهواء ON AIR" : "ON AIR"
        case .preview: arabic ? "معاينة PREVIEW" : "PREVIEW"
        case .none: arabic ? "خامل" : "STANDBY"
        }
        Text(label)
            .font(.system(size: 10, weight: .heavy))
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(bg, in: Capsule())
            .foregroundStyle(.white)
    }
}

struct MetricChipView: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
    }
}

struct AudioLevelBarView: View {
    let db: Int
    let muted: Bool
    let dropout: Bool

    private var fraction: Double {
        if muted { return 0.0 }
        return min(1.0, max(0.0, Double(db + 60) / 60.0))
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: muted ? "mic.slash.fill" : "mic.fill")
                .font(.system(size: 10))
                .foregroundStyle(muted ? StudioPalette.programRed : (dropout ? StudioPalette.warningAmber : StudioPalette.previewGreen))
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3).fill(Color.primary.opacity(0.12))
                    RoundedRectangle(cornerRadius: 3)
                        .fill(muted ? Color.gray : (fraction > 0.85 ? StudioPalette.warningAmber : StudioPalette.previewGreen))
                        .frame(width: geo.size.width * fraction)
                }
            }
            .frame(height: 6)
            Text(muted ? "MUTE" : "\(db) dB")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .trailing)
        }
    }
}

struct EmptyStudioStateView: View {
    let icon: String
    let title: String
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        StudioCard {
            VStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 28))
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.headline)
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
                if let actionTitle, let action {
                    Button(actionTitle, action: action)
                        .buttonStyle(.borderedProminent)
                        .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)
        }
    }
}

enum QrCodeHelper {
    static func renderImage(text: String, size: CGFloat = 132) -> NSImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 6, y: 6))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: size, height: size))
    }
}
