import SwiftUI
import WebKit

struct WebRtcPreviewView: NSViewRepresentable {
    let urlString: String
    let slotId: String
    let onTelemetry: @MainActor (String, WebRtcTelemetry) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(slotId: slotId, onTelemetry: onTelemetry)
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.mediaTypesRequiringUserActionForPlayback = []
        let controller = WKUserContentController()
        controller.add(context.coordinator, name: "webrtcStats")
        config.userContentController = controller

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.setValue(false, forKey: "drawsBackground")
        context.coordinator.loadedUrl = urlString
        if let url = URL(string: urlString) {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
        if context.coordinator.loadedUrl != urlString, let url = URL(string: urlString) {
            context.coordinator.loadedUrl = urlString
            nsView.load(URLRequest(url: url))
        }
    }

    static func dismantleNSView(_ nsView: WKWebView, coordinator: Coordinator) {
        nsView.configuration.userContentController.removeScriptMessageHandler(forName: "webrtcStats")
        nsView.loadHTMLString("", baseURL: nil)
    }

    final class Coordinator: NSObject, WKScriptMessageHandler {
        let slotId: String
        let onTelemetry: @MainActor (String, WebRtcTelemetry) -> Void
        var loadedUrl: String = ""

        init(slotId: String, onTelemetry: @escaping @MainActor (String, WebRtcTelemetry) -> Void) {
            self.slotId = slotId
            self.onTelemetry = onTelemetry
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "webrtcStats",
                  let dict = message.body as? [String: Any] else { return }
            let frames = dict["framesDecoded"] as? Int ?? 0
            let telemetry = WebRtcTelemetry(
                width: dict["width"] as? Int ?? 0,
                height: dict["height"] as? Int ?? 0,
                fps: dict["fps"] as? Int ?? 0,
                bitrateKbps: dict["bitrateKbps"] as? Int ?? 0,
                rttMs: dict["rttMs"] as? Int ?? 0,
                packetLoss: dict["packetLoss"] as? Int ?? 0,
                framesDecoded: frames,
                connectionState: dict["connectionState"] as? String ?? "new",
                lastFrameAt: frames > 0 ? Date() : nil
            )
            let targetSlot = slotId
            let cb = onTelemetry
            Task { @MainActor in
                cb(targetSlot, telemetry)
            }
        }
    }
}
