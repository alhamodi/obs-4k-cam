import Foundation

enum ObsWebSocketError: LocalizedError {
    case connectionFailed(String)
    case authFailed
    case requestFailed(String)

    var errorDescription: String? {
        switch self {
        case .connectionFailed(let msg): return "تعذر الاتصال بـ OBS WebSocket: \(msg)"
        case .authFailed: return "كلمة مرور OBS WebSocket مطلوبة أو غير صحيحة"
        case .requestFailed(let msg): return "خطأ من OBS: \(msg)"
        }
    }
}

struct ObsStatusSnapshot {
    let obsVersion: String
    let activeScene: String
    let isStreaming: Bool
    let isRecording: Bool
    let srtSourceConfigured: Bool
}

enum ObsWebSocketClient {
    static let defaultInputName = "OBS 4K Cam (SRT)"

    static func fetchStatus(wsPort: Int = 4455, password: String = "") async throws -> ObsStatusSnapshot {
        let (task, _) = try await connectAndIdentify(wsPort: wsPort, password: password)
        defer { task.cancel(with: .goingAway, reason: nil) }

        let versionResp = try await sendRequest(task: task, type: "GetVersion", data: [:], id: "ver-1")
        let versionData = versionResp["responseData"] as? [String: Any]
        let obsVersion = versionData?["obsVersion"] as? String ?? "-"

        let sceneResp = try await sendRequest(task: task, type: "GetCurrentProgramScene", data: [:], id: "scene-1")
        let activeScene = (sceneResp["responseData"] as? [String: Any])?["currentProgramSceneName"] as? String ?? "-"

        let streamResp = try await sendRequest(task: task, type: "GetStreamStatus", data: [:], id: "stream-1")
        let isStreaming = ((streamResp["responseData"] as? [String: Any])?["outputActive"] as? Bool) ?? false

        let recResp = try await sendRequest(task: task, type: "GetRecordStatus", data: [:], id: "rec-1")
        let isRecording = ((recResp["responseData"] as? [String: Any])?["outputActive"] as? Bool) ?? false

        let inputResp = try await sendRequest(
            task: task,
            type: "GetInputSettings",
            data: ["inputName": defaultInputName],
            id: "check-1"
        )
        let srtExists = ((inputResp["requestStatus"] as? [String: Any])?["result"] as? Bool) == true

        return ObsStatusSnapshot(
            obsVersion: obsVersion,
            activeScene: activeScene,
            isStreaming: isStreaming,
            isRecording: isRecording,
            srtSourceConfigured: srtExists
        )
    }

    static func upsertSrtSource(
        srtPort: Int,
        latencyMs: Int,
        wsPort: Int = 4455,
        password: String = ""
    ) async throws -> String {
        let (task, _) = try await connectAndIdentify(wsPort: wsPort, password: password)
        defer { task.cancel(with: .goingAway, reason: nil) }

        let sceneResp = try await sendRequest(
            task: task,
            type: "GetCurrentProgramScene",
            data: [:],
            id: "scene-1"
        )
        let sceneName = (sceneResp["responseData"] as? [String: Any])?["currentProgramSceneName"] as? String ?? ""

        let srtUrl = SrtUrlBuilder.listenerUrl(port: srtPort, latencyMs: latencyMs)
        let inputSettings: [String: Any] = [
            "is_local_file": false,
            "input": srtUrl,
            "input_format": "mpegts",
            "buffering_mb": 0,
            "hw_decode": true,
            "reconnect_delay_sec": 2,
            "restart_on_activate": false
        ]

        let checkResp = try await sendRequest(
            task: task,
            type: "GetInputSettings",
            data: ["inputName": defaultInputName],
            id: "check-1"
        )
        let exists = ((checkResp["requestStatus"] as? [String: Any])?["result"] as? Bool) == true

        if exists {
            let updateResp = try await sendRequest(
                task: task,
                type: "SetInputSettings",
                data: [
                    "inputName": defaultInputName,
                    "inputSettings": inputSettings,
                    "overlay": true
                ],
                id: "update-1"
            )
            try assertSuccess(updateResp)
            return "تم تحديث المصدر \"\(defaultInputName)\" بنجاح"
        } else {
            guard !sceneName.isEmpty else {
                throw ObsWebSocketError.requestFailed("لم يتم العثور على مشهد نشط في OBS")
            }
            let createResp = try await sendRequest(
                task: task,
                type: "CreateInput",
                data: [
                    "sceneName": sceneName,
                    "inputName": defaultInputName,
                    "inputKind": "ffmpeg_source",
                    "inputSettings": inputSettings,
                    "sceneItemEnabled": true
                ],
                id: "create-1"
            )
            try assertSuccess(createResp)
            return "تمت إضافة \"\(defaultInputName)\" إلى مشهد \"\(sceneName)\""
        }
    }

    private static func connectAndIdentify(
        wsPort: Int,
        password: String
    ) async throws -> (URLSessionWebSocketTask, URLSession) {
        guard let url = URL(string: "ws://127.0.0.1:\(wsPort)") else {
            throw ObsWebSocketError.connectionFailed("رابط غير صالح")
        }
        let session = URLSession(configuration: .ephemeral)
        let task = session.webSocketTask(with: url)
        task.resume()

        let hello = try await receiveJson(task: task)
        guard (hello["op"] as? Int) == 0,
              let d = hello["d"] as? [String: Any] else {
            task.cancel(with: .goingAway, reason: nil)
            throw ObsWebSocketError.connectionFailed("رد غير متوقع من OBS")
        }

        var identifyData: [String: Any] = ["rpcVersion": 1]
        if let auth = d["authentication"] as? [String: Any],
           let challenge = auth["challenge"] as? String,
           let salt = auth["salt"] as? String {
            guard !password.isEmpty else {
                task.cancel(with: .goingAway, reason: nil)
                throw ObsWebSocketError.authFailed
            }
            identifyData["authentication"] = ObsAuthHelper.computeAuthResponse(
                password: password,
                salt: salt,
                challenge: challenge
            )
        }
        try await sendJson(task: task, payload: ["op": 1, "d": identifyData])

        let identified = try await receiveJson(task: task)
        guard (identified["op"] as? Int) == 2 else {
            task.cancel(with: .goingAway, reason: nil)
            throw ObsWebSocketError.authFailed
        }
        return (task, session)
    }

    private static func sendRequest(
        task: URLSessionWebSocketTask,
        type: String,
        data: [String: Any],
        id: String
    ) async throws -> [String: Any] {
        let payload: [String: Any] = [
            "op": 6,
            "d": [
                "requestType": type,
                "requestId": id,
                "requestData": data
            ]
        ]
        try await sendJson(task: task, payload: payload)
        while true {
            let msg = try await receiveJson(task: task)
            if (msg["op"] as? Int) == 7,
               let d = msg["d"] as? [String: Any],
               (d["requestId"] as? String) == id {
                return d
            }
        }
    }

    private static func assertSuccess(_ response: [String: Any]) throws {
        guard let status = response["requestStatus"] as? [String: Any],
              (status["result"] as? Bool) == true else {
            let status = response["requestStatus"] as? [String: Any]
            let comment = status?["comment"] as? String ?? "فشل الطلب"
            throw ObsWebSocketError.requestFailed(comment)
        }
    }

    private static func sendJson(task: URLSessionWebSocketTask, payload: [String: Any]) async throws {
        let data = try JSONSerialization.data(withJSONObject: payload)
        guard let text = String(data: data, encoding: .utf8) else { return }
        try await task.send(.string(text))
    }

    private static func receiveJson(task: URLSessionWebSocketTask) async throws -> [String: Any] {
        let message = try await task.receive()
        let data: Data
        switch message {
        case .string(let text):
            data = Data(text.utf8)
        case .data(let raw):
            data = raw
        @unknown default:
            return [:]
        }
        return (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }
}
