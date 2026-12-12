import CryptoKit
import Foundation

enum ObsWebSocketError: LocalizedError {
    case connectionFailed(String)
    case authFailed
    case requestFailed(String)

    var errorDescription: String? {
        switch self {
        case .connectionFailed(let msg): return "تعذر الاتصال بـ OBS WebSocket: \(msg)"
        case .authFailed: return "كلمة مرور OBS WebSocket غير صحيحة"
        case .requestFailed(let msg): return "خطأ من OBS: \(msg)"
        }
    }
}

enum ObsWebSocketClient {
    static let defaultInputName = "OBS 4K Cam (SRT)"

    static func upsertSrtSource(
        srtPort: Int,
        latencyMs: Int,
        wsPort: Int = 4455,
        password: String = ""
    ) async throws -> String {
        guard let url = URL(string: "ws://127.0.0.1:\(wsPort)") else {
            throw ObsWebSocketError.connectionFailed("رابط غير صالح")
        }

        let session = URLSession(configuration: .ephemeral)
        let task = session.webSocketTask(with: url)
        task.resume()
        defer { task.cancel(with: .goingAway, reason: nil) }

        // 1. Receive Hello (op == 0)
        let hello = try await receiveJson(task: task)
        guard (hello["op"] as? Int) == 0,
              let d = hello["d"] as? [String: Any] else {
            throw ObsWebSocketError.connectionFailed("رد غير متوقع من OBS")
        }

        // 2. Send Identify (op == 1)
        var identifyData: [String: Any] = ["rpcVersion": 1]
        if let auth = d["authentication"] as? [String: Any],
           let challenge = auth["challenge"] as? String,
           let salt = auth["salt"] as? String {
            guard !password.isEmpty else {
                throw ObsWebSocketError.authFailed
            }
            identifyData["authentication"] = makeAuthResponse(
                password: password,
                salt: salt,
                challenge: challenge
            )
        }
        try await sendJson(task: task, payload: ["op": 1, "d": identifyData])

        // 3. Receive Identified (op == 2)
        let identified = try await receiveJson(task: task)
        guard (identified["op"] as? Int) == 2 else {
            throw ObsWebSocketError.authFailed
        }

        // 4. GetCurrentProgramScene
        let sceneResp = try await sendRequest(
            task: task,
            type: "GetCurrentProgramScene",
            data: [:],
            id: "scene-1"
        )
        let sceneName = (sceneResp["responseData"] as? [String: Any])?["currentProgramSceneName"] as? String ?? ""

        let srtUrl = "srt://0.0.0.0:\(srtPort)?mode=listener&latency=\(latencyMs * 1000)"
        let inputSettings: [String: Any] = [
            "is_local_file": false,
            "input": srtUrl,
            "input_format": "mpegts",
            "buffering_mb": 0,
            "hw_decode": true,
            "reconnect_delay_sec": 2,
            "restart_on_activate": false
        ]

        // 5. Check if input exists
        let checkResp = try await sendRequest(
            task: task,
            type: "GetInputSettings",
            data: ["inputName": defaultInputName],
            id: "check-1"
        )
        let checkStatus = checkResp["requestStatus"] as? [String: Any]
        let exists = (checkStatus?["result"] as? Bool) == true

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

    private static func makeAuthResponse(password: String, salt: String, challenge: String) -> String {
        let secretDigest = SHA256.hash(data: Data((password + salt).utf8))
        let base64Secret = Data(secretDigest).base64EncodedString()
        let authDigest = SHA256.hash(data: Data((base64Secret + challenge).utf8))
        return Data(authDigest).base64EncodedString()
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
