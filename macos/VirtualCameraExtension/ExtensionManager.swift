import Foundation
import SystemExtensions

enum VirtualCameraInstallState: Sendable, Hashable {
    case active
    case bundledNotSigned
    case notInstalled
    case waitingUserApproval
    case failed(String)

    func label(arabic: Bool) -> String {
        switch self {
        case .active:
            return arabic ? "مفعّلة ونشطة في النظام" : "Active in CoreMediaIO"
        case .bundledNotSigned:
            return arabic
                ? "الوحدة جاهزة برمجياً لكن التفعيل محجوب (بدون شهادة Apple Developer موقّعة)"
                : "Extension built; System Extension activation blocked (Ad-hoc signing only)"
        case .notInstalled:
            return arabic ? "غير مثبّتة في النظام (اضغط تفعيل بعد التوقيع)" : "Not Activated (Requires Signed App)"
        case .waitingUserApproval:
            return arabic ? "بانتظار الموافقة من System Settings" : "Awaiting User Approval in System Settings"
        case .failed(let msg):
            return arabic ? "تعذر التفعيل: \(msg)" : "Activation Error: \(msg)"
        }
    }
}

enum VirtualCameraExtensionInspector {
    static let extensionBundleId = "com.obscam.srt4k.mac.vcam"

    static func inspectStatus() -> VirtualCameraInstallState {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/systemextensionsctl")
        proc.arguments = ["list"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        proc.standardInput = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
            let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            for line in output.split(separator: "\n") where line.contains(extensionBundleId) {
                if line.contains("activated enabled") {
                    return .active
                }
                if line.contains("waiting for user") {
                    return .waitingUserApproval
                }
            }
        } catch {
            return .failed(error.localizedDescription)
        }

        // Check if current app bundle is ad-hoc signed or has a Developer ID
        if !hasDeveloperSigningIdentity() {
            return .bundledNotSigned
        }
        return .notInstalled
    }

    static func hasDeveloperSigningIdentity() -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        proc.arguments = ["find-identity", "-v", "-p", "codesigning"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        proc.standardInput = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
            let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            return !output.contains("0 valid identities found") && output.contains(")")
        } catch {
            return false
        }
    }
}
