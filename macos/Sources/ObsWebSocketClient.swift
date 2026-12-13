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

struct ObsStatusSnapshot: Sendable {
    let obsVersion: String
    let activeScene: String
    let previewScene: String?
    let isStreaming: Bool
    let isRecording: Bool
    let srtSourceConfigured: Bool
    let programEnabledSources: Set<String>
    let previewEnabledSources: Set<String>

    func tally(forSourceName name: String) -> TallyState {
        if programEnabledSources.contains(name) {
            return .program
        }
        if previewEnabledSources.contains(name) {
            return .preview
        }
        return .none
    }
}

enum ObsWebSocketClient {
    static let defaultInputName = "OBS 4K Cam (SRT)"

    static func fetchStatus(wsPort: Int = 4455, password: String = "") async throws -> ObsStatusSnapshot {
        let (task, session) = try await connectAndIdentify(wsPort: wsPort, password: password)
        defer {
            task.cancel(with: .goingAway, reason: nil)
            session.finishTasksAndInvalidate()
        }

        let versionResp = try await sendRequest(task: task, type: "GetVersion", data: [:], id: "ver-1")
        let versionData = versionResp["responseData"] as? [String: Any]
        let obsVersion = versionData?["obsVersion"] as? String ?? "-"

        let sceneResp = try await sendRequest(task: task, type: "GetCurrentProgramScene", data: [:], id: "scene-1")
        let activeScene = (sceneResp["responseData"] as? [String: Any])?["currentProgramSceneName"] as? String ?? "-"

        let previewResp = try await sendRequest(task: task, type: "GetCurrentPreviewScene", data: [:], id: "preview-1")
        let previewOk = ((previewResp["requestStatus"] as? [String: Any])?["result"] as? Bool) == true
        let previewScene = previewOk
            ? ((previewResp["responseData"] as? [String: Any])?["currentPreviewSceneName"] as? String)
            : nil

        let programSources = try await fetchEnabledSourceNames(task: task, sceneName: activeScene, id: "items-prog")
        let previewSources: Set<String>
        if let pScene = previewScene, pScene != activeScene {
            previewSources = try await fetchEnabledSourceNames(task: task, sceneName: pScene, id: "items-prev")
        } else {
            previewSources = []
        }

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
            previewScene: previewScene,
            isStreaming: isStreaming,
            isRecording: isRecording,
            srtSourceConfigured: srtExists,
            programEnabledSources: programSources,
            previewEnabledSources: previewSources
        )
    }

    static func upsertSrtSource(
        inputName: String = defaultInputName,
        srtPort: Int,
        latencyMs: Int,
        wsPort: Int = 4455,
        password: String = ""
    ) async throws -> String {
        let (task, session) = try await connectAndIdentify(wsPort: wsPort, password: password)
        defer {
            task.cancel(with: .goingAway, reason: nil)
            session.finishTasksAndInvalidate()
        }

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
            data: ["inputName": inputName],
            id: "check-1"
        )
        let exists = ((checkResp["requestStatus"] as? [String: Any])?["result"] as? Bool) == true

        if exists {
            let updateResp = try await sendRequest(
                task: task,
                type: "SetInputSettings",
                data: [
                    "inputName": inputName,
                    "inputSettings": inputSettings,
                    "overlay": true
                ],
                id: "update-1"
            )
            try assertSuccess(updateResp)
            return "تم تحديث المصدر \"\(inputName)\" (Port \(srtPort))"
        } else {
            guard !sceneName.isEmpty else {
                throw ObsWebSocketError.requestFailed("لم يتم العثور على مشهد نشط في OBS")
            }
            let createResp = try await sendRequest(
                task: task,
                type: "CreateInput",
                data: [
                    "sceneName": sceneName,
                    "inputName": inputName,
                    "inputKind": "ffmpeg_source",
                    "inputSettings": inputSettings,
                    "sceneItemEnabled": true
                ],
                id: "create-1"
            )
            try assertSuccess(createResp)
            return "تمت إضافة \"\(inputName)\" إلى مشهد \"\(sceneName)\" (Port \(srtPort))"
        }
    }

    static func fetchSourceScreenshot(
        sourceName: String = defaultInputName,
        imageWidth: Int = 480,
        wsPort: Int = 4455,
        password: String = ""
    ) async throws -> Data? {
        let (task, session) = try await connectAndIdentify(wsPort: wsPort, password: password)
        defer {
            task.cancel(with: .goingAway, reason: nil)
            session.finishTasksAndInvalidate()
        }

        let resp = try await sendRequest(
            task: task,
            type: "GetSourceScreenshot",
            data: [
                "sourceName": sourceName,
                "imageFormat": "png",
                "imageWidth": imageWidth
            ],
            id: "shot-1"
        )
        try assertSuccess(resp)
        guard let imageDataString = (resp["responseData"] as? [String: Any])?["imageData"] as? String else {
            return nil
        }
        let base64 = imageDataString
            .replacingOccurrences(of: "data:image/png;base64,", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return Data(base64Encoded: base64)
    }

    static func setStreamActive(
        _ active: Bool,
        wsPort: Int = 4455,
        password: String = ""
    ) async throws {
        let (task, session) = try await connectAndIdentify(wsPort: wsPort, password: password)
        defer {
            task.cancel(with: .goingAway, reason: nil)
            session.finishTasksAndInvalidate()
        }
        let resp = try await sendRequest(
            task: task,
            type: active ? "StartStream" : "StopStream",
            data: [:],
            id: "toggle-stream-1"
        )
        try assertSuccess(resp)
    }

    static func setRecordActive(
        _ active: Bool,
        wsPort: Int = 4455,
        password: String = ""
    ) async throws {
        let (task, session) = try await connectAndIdentify(wsPort: wsPort, password: password)
        defer {
            task.cancel(with: .goingAway, reason: nil)
            session.finishTasksAndInvalidate()
        }
        let resp = try await sendRequest(
            task: task,
            type: active ? "StartRecord" : "StopRecord",
            data: [:],
            id: "toggle-rec-1"
        )
        try assertSuccess(resp)
    }

    private static func fetchEnabledSourceNames(
        task: URLSessionWebSocketTask,
        sceneName: String,
        id: String
    ) async throws -> Set<String> {
        guard !sceneName.isEmpty, sceneName != "-" else { return [] }
        let resp = try await sendRequest(
            task: task,
            type: "GetSceneItemList",
            data: ["sceneName": sceneName],
            id: id
        )
        let ok = ((resp["requestStatus"] as? [String: Any])?["result"] as? Bool) == true
        guard ok, let items = (resp["responseData"] as? [String: Any])?["sceneItems"] as? [[String: Any]] else {
            return []
        }
        var enabled = Set<String>()
        for item in items {
            let isOn = (item["sceneItemEnabled"] as? Bool) ?? true
            if isOn, let name = item["sourceName"] as? String {
                enabled.insert(name)
            }
        }
        return enabled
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
