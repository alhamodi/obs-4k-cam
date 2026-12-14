import Foundation

enum ObsConnectionState: String, Sendable {
    case connected
    case connecting
    case authError
    case disconnected
}

struct ObsInputSummary: Sendable, Hashable, Identifiable {
    var id: String { "\(inputKind)::\(inputName)" }
    let inputName: String
    let inputKind: String
}

struct ObsConnectionDiagnostics: Sendable {
    let obsVersion: String
    let obsWebSocketVersion: String
    let rpcVersion: Int
    let sceneCount: Int
    let inputCount: Int
    let activeFps: Double
    let cpuUsage: Double
    let memoryUsageMb: Double
    let scenes: [String]
    let inputs: [ObsInputSummary]
}

enum ObsWebSocketError: LocalizedError {
    case portClosed(Int)
    case passwordRequired
    case authFailed
    case timeout(Int)
    case connectionFailed(String)
    case requestFailed(String)

    var isAuthIssue: Bool {
        switch self {
        case .passwordRequired, .authFailed:
            return true
        default:
            return false
        }
    }

    var errorDescription: String? {
        switch self {
        case .portClosed(let port):
            return "تعذر الوصول إلى خادم OBS WebSocket على المنفذ \(port). تأكد من فتح OBS وتفعيل WebSocket Server من Tools → WebSocket Server Settings."
        case .passwordRequired:
            return "OBS WebSocket يتطلب كلمة مرور. أدخل كلمة المرور ثم اضغط «اختبار وحفظ في Keychain»."
        case .authFailed:
            return "كلمة مرور OBS WebSocket غير صحيحة (رفضها OBS برمز 4009). انسخ كلمة المرور الصحيحة من OBS Show Connect Info وأعد المحاولة."
        case .timeout(let port):
            return "انتهت مهلة الاتصال بخادم OBS WebSocket على المنفذ \(port)."
        case .connectionFailed(let msg):
            return "تعذر الاتصال بـ OBS WebSocket: \(msg)"
        case .requestFailed(let msg):
            return "خطأ من OBS: \(msg)"
        }
    }
}

struct ObsAudioInputStatus: Sendable, Hashable {
    let inputName: String
    let volumeDb: Double
    let isMuted: Bool
    let syncOffsetMs: Int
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

struct ObsStudioState: Sendable {
    let snapshot: ObsStatusSnapshot
    let studioModeEnabled: Bool
    let scenes: [String]
    let transitions: [String]
    let currentTransition: String
    let transitionDurationMs: Int
    let streamTimecode: String
    let recordTimecode: String
    let audioInputs: [String: ObsAudioInputStatus]
    let obsWebSocketVersion: String
    let activeFps: Double
    let cpuUsage: Double
    let memoryUsageMb: Double
    let allInputs: [ObsInputSummary]
}

enum ObsWebSocketClient {
    static let defaultInputName = "OBS 4K Cam (SRT)"

    static func testConnection(wsPort: Int = 4455, password: String = "") async throws -> ObsConnectionDiagnostics {
        let ((task, session), helloInfo) = try await connectAndIdentifyDetailed(wsPort: wsPort, password: password)
        defer {
            task.cancel(with: .goingAway, reason: nil)
            session.finishTasksAndInvalidate()
        }

        let verResp = try await sendRequest(task: task, type: "GetVersion", data: [:], id: "diag-ver")
        let verData = verResp["responseData"] as? [String: Any]
        let obsVer = verData?["obsVersion"] as? String ?? "-"
        let wsVer = verData?["obsWebSocketVersion"] as? String ?? helloInfo.obsWebSocketVersion

        let statsResp = try await sendRequest(task: task, type: "GetStats", data: [:], id: "diag-stats")
        let statsData = statsResp["responseData"] as? [String: Any]
        let fps = statsData?["activeFps"] as? Double ?? 0
        let cpu = statsData?["cpuUsage"] as? Double ?? 0
        let mem = statsData?["memoryUsage"] as? Double ?? 0

        let scenesResp = try await sendRequest(task: task, type: "GetSceneList", data: [:], id: "diag-scenes")
        let rawScenes = ((scenesResp["responseData"] as? [String: Any])?["scenes"] as? [[String: Any]]) ?? []
        let sceneNames = rawScenes.compactMap { $0["sceneName"] as? String }.reversed().map { $0 }

        let inputsResp = try await sendRequest(task: task, type: "GetInputList", data: [:], id: "diag-inputs")
        let rawInputs = ((inputsResp["responseData"] as? [String: Any])?["inputs"] as? [[String: Any]]) ?? []
        let inputs: [ObsInputSummary] = rawInputs.compactMap { item in
            guard let name = item["inputName"] as? String,
                  let kind = item["inputKind"] as? String else { return nil }
            return ObsInputSummary(inputName: name, inputKind: kind)
        }

        return ObsConnectionDiagnostics(
            obsVersion: obsVer,
            obsWebSocketVersion: wsVer,
            rpcVersion: helloInfo.rpcVersion,
            sceneCount: sceneNames.count,
            inputCount: inputs.count,
            activeFps: fps,
            cpuUsage: cpu,
            memoryUsageMb: mem,
            scenes: sceneNames,
            inputs: inputs
        )
    }

    static func getSourceActive(
        sourceName: String,
        wsPort: Int = 4455,
        password: String = ""
    ) async throws -> (videoActive: Bool, videoShowing: Bool) {
        let (task, session) = try await connectAndIdentify(wsPort: wsPort, password: password)
        defer {
            task.cancel(with: .goingAway, reason: nil)
            session.finishTasksAndInvalidate()
        }
        let resp = try await sendRequest(task: task, type: "GetSourceActive", data: ["sourceName": sourceName], id: "src-act")
        try assertSuccess(resp)
        let data = resp["responseData"] as? [String: Any]
        return (
            videoActive: (data?["videoActive"] as? Bool) ?? false,
            videoShowing: (data?["videoShowing"] as? Bool) ?? false
        )
    }

    static func fetchStatus(wsPort: Int = 4455, password: String = "") async throws -> ObsStatusSnapshot {
        let state = try await fetchStudioState(trackedInputs: [defaultInputName], wsPort: wsPort, password: password)
        return state.snapshot
    }

    static func fetchStudioState(
        trackedInputs: [String] = [defaultInputName],
        wsPort: Int = 4455,
        password: String = ""
    ) async throws -> ObsStudioState {
        let ((task, session), helloInfo) = try await connectAndIdentifyDetailed(wsPort: wsPort, password: password)
        defer {
            task.cancel(with: .goingAway, reason: nil)
            session.finishTasksAndInvalidate()
        }

        let versionResp = try await sendRequest(task: task, type: "GetVersion", data: [:], id: "ver-1")
        let versionData = versionResp["responseData"] as? [String: Any]
        let obsVersion = versionData?["obsVersion"] as? String ?? "-"
        let obsWsVersion = versionData?["obsWebSocketVersion"] as? String ?? helloInfo.obsWebSocketVersion

        let statsResp = try await sendRequest(task: task, type: "GetStats", data: [:], id: "stats-1")
        let statsData = statsResp["responseData"] as? [String: Any]
        let activeFps = statsData?["activeFps"] as? Double ?? 0
        let cpuUsage = statsData?["cpuUsage"] as? Double ?? 0
        let memoryUsageMb = statsData?["memoryUsage"] as? Double ?? 0

        let inputsResp = try await sendRequest(task: task, type: "GetInputList", data: [:], id: "ilist-1")
        let rawInputs = ((inputsResp["responseData"] as? [String: Any])?["inputs"] as? [[String: Any]]) ?? []
        let allInputs: [ObsInputSummary] = rawInputs.compactMap { item in
            guard let name = item["inputName"] as? String,
                  let kind = item["inputKind"] as? String else { return nil }
            return ObsInputSummary(inputName: name, inputKind: kind)
        }

        let studioResp = try await sendRequest(task: task, type: "GetStudioModeEnabled", data: [:], id: "studio-1")
        let studioModeEnabled = ((studioResp["responseData"] as? [String: Any])?["studioModeEnabled"] as? Bool) ?? false

        let sceneListResp = try await sendRequest(task: task, type: "GetSceneList", data: [:], id: "slist-1")
        let rawScenes = ((sceneListResp["responseData"] as? [String: Any])?["scenes"] as? [[String: Any]]) ?? []
        let scenes = rawScenes.compactMap { $0["sceneName"] as? String }.reversed().map { $0 }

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

        let transListResp = try await sendRequest(task: task, type: "GetSceneTransitionList", data: [:], id: "tlist-1")
        let transData = transListResp["responseData"] as? [String: Any]
        let currentTransition = transData?["currentSceneTransitionName"] as? String ?? "Cut"
        let transitions = ((transData?["transitions"] as? [[String: Any]]) ?? []).compactMap { $0["transitionName"] as? String }

        let curTransResp = try await sendRequest(task: task, type: "GetCurrentSceneTransition", data: [:], id: "tcur-1")
        let transitionDurationMs = ((curTransResp["responseData"] as? [String: Any])?["transitionDuration"] as? Int) ?? 300

        let streamResp = try await sendRequest(task: task, type: "GetStreamStatus", data: [:], id: "stream-1")
        let streamData = streamResp["responseData"] as? [String: Any]
        let isStreaming = (streamData?["outputActive"] as? Bool) ?? false
        let streamTimecode = streamData?["outputTimecode"] as? String ?? "00:00:00"

        let recResp = try await sendRequest(task: task, type: "GetRecordStatus", data: [:], id: "rec-1")
        let recData = recResp["responseData"] as? [String: Any]
        let isRecording = (recData?["outputActive"] as? Bool) ?? false
        let recordTimecode = recData?["outputTimecode"] as? String ?? "00:00:00"

        let inputResp = try await sendRequest(
            task: task,
            type: "GetInputSettings",
            data: ["inputName": defaultInputName],
            id: "check-1"
        )
        let srtExists = ((inputResp["requestStatus"] as? [String: Any])?["result"] as? Bool) == true

        var audioInputs: [String: ObsAudioInputStatus] = [:]
        for (idx, name) in Set(trackedInputs).enumerated() {
            let volResp = try await sendRequest(task: task, type: "GetInputVolume", data: ["inputName": name], id: "vol-\(idx)")
            guard ((volResp["requestStatus"] as? [String: Any])?["result"] as? Bool) == true else { continue }
            let volDb = ((volResp["responseData"] as? [String: Any])?["inputVolumeDb"] as? Double) ?? 0.0

            let muteResp = try await sendRequest(task: task, type: "GetInputMute", data: ["inputName": name], id: "mute-\(idx)")
            let isMuted = ((muteResp["responseData"] as? [String: Any])?["inputMuted"] as? Bool) ?? false

            let syncResp = try await sendRequest(task: task, type: "GetInputAudioSyncOffset", data: ["inputName": name], id: "sync-\(idx)")
            let syncNs = ((syncResp["responseData"] as? [String: Any])?["inputAudioSyncOffset"] as? Int) ?? 0

            audioInputs[name] = ObsAudioInputStatus(
                inputName: name,
                volumeDb: volDb,
                isMuted: isMuted,
                syncOffsetMs: syncNs / 1_000_000
            )
        }

        let snapshot = ObsStatusSnapshot(
            obsVersion: obsVersion,
            activeScene: activeScene,
            previewScene: previewScene,
            isStreaming: isStreaming,
            isRecording: isRecording,
            srtSourceConfigured: srtExists,
            programEnabledSources: programSources,
            previewEnabledSources: previewSources
        )

        return ObsStudioState(
            snapshot: snapshot,
            studioModeEnabled: studioModeEnabled,
            scenes: scenes.isEmpty ? [activeScene] : scenes,
            transitions: transitions,
            currentTransition: currentTransition,
            transitionDurationMs: transitionDurationMs,
            streamTimecode: streamTimecode,
            recordTimecode: recordTimecode,
            audioInputs: audioInputs,
            obsWebSocketVersion: obsWsVersion,
            activeFps: activeFps,
            cpuUsage: cpuUsage,
            memoryUsageMb: memoryUsageMb,
            allInputs: allInputs
        )
    }

    static func createSceneIfNeeded(
        sceneName: String,
        wsPort: Int = 4455,
        password: String = ""
    ) async throws {
        let (task, session) = try await connectAndIdentify(wsPort: wsPort, password: password)
        defer {
            task.cancel(with: .goingAway, reason: nil)
            session.finishTasksAndInvalidate()
        }
        try await ensureScene(task: task, sceneName: sceneName)
    }

    private static func ensureScene(task: URLSessionWebSocketTask, sceneName: String) async throws {
        let resp = try await sendRequest(
            task: task,
            type: "CreateScene",
            data: ["sceneName": sceneName],
            id: "cscene-\(UUID().uuidString.prefix(6))"
        )
        let status = resp["requestStatus"] as? [String: Any]
        let ok = (status?["result"] as? Bool) == true
        let code = (status?["code"] as? Int) ?? 0
        // 601 == ResourceAlreadyExists in OBS WebSocket v5
        if !ok && code != 601 {
            let comment = status?["comment"] as? String ?? "Failed creating scene \(sceneName)"
            throw ObsWebSocketError.requestFailed(comment)
        }
    }

    static func upsertSrtSource(
        inputName: String = defaultInputName,
        srtPort: Int,
        latencyMs: Int,
        wsPort: Int = 4455,
        password: String = "",
        sceneName: String? = nil,
        inputUrlOverride: String? = nil
    ) async throws -> String {
        let srtUrl = inputUrlOverride ?? SrtUrlBuilder.listenerUrl(port: srtPort, latencyMs: latencyMs)
        let v = try await addOrUpdateCamera(
            sceneName: sceneName,
            inputName: inputName,
            srtUrl: srtUrl,
            wsPort: wsPort,
            password: password
        )
        let sceneLabel = sceneName ?? "Active Scene"
        return v.attachedToScene
            ? "تم ربط والتحقق من \"\(inputName)\" في \"\(sceneLabel)\" (\(v.mediaState))"
            : "تم تحديث المصدر \"\(inputName)\""
    }

    static func addOrUpdateCamera(
        sceneName: String? = nil,
        inputName: String,
        srtUrl: String,
        wsPort: Int = 4455,
        password: String = ""
    ) async throws -> ObsMediaVerification {
        let (task, session) = try await connectAndIdentify(wsPort: wsPort, password: password)
        defer {
            task.cancel(with: .goingAway, reason: nil)
            session.finishTasksAndInvalidate()
        }

        let targetScene: String
        if let explicitScene = sceneName, !explicitScene.isEmpty {
            try await ensureScene(task: task, sceneName: explicitScene)
            targetScene = explicitScene
        } else {
            let sceneResp = try await sendRequest(
                task: task,
                type: "GetCurrentProgramScene",
                data: [:],
                id: "scene-1"
            )
            targetScene = (sceneResp["responseData"] as? [String: Any])?["currentProgramSceneName"] as? String ?? ""
        }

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

            if !targetScene.isEmpty {
                try await ensureSceneItemAttachedAndEnabled(task: task, sceneName: targetScene, sourceName: inputName)
            }
            _ = try? await sendRequest(
                task: task,
                type: "TriggerMediaInputAction",
                data: [
                    "inputName": inputName,
                    "mediaAction": "OBS_WEBSOCKET_MEDIA_INPUT_ACTION_RESTART"
                ],
                id: "restart-1"
            )
        } else {
            guard !targetScene.isEmpty else {
                throw ObsWebSocketError.requestFailed("لم يتم العثور على مشهد نشط في OBS")
            }
            let createResp = try await sendRequest(
                task: task,
                type: "CreateInput",
                data: [
                    "sceneName": targetScene,
                    "inputName": inputName,
                    "inputKind": "ffmpeg_source",
                    "inputSettings": inputSettings,
                    "sceneItemEnabled": true
                ],
                id: "create-1"
            )
            try assertSuccess(createResp)
        }

        return try await verifyCameraSourceInternal(
            task: task,
            sceneName: targetScene,
            inputName: inputName
        )
    }

    static func verifyCameraSource(
        sceneName: String,
        inputName: String,
        wsPort: Int = 4455,
        password: String = ""
    ) async throws -> ObsMediaVerification {
        let (task, session) = try await connectAndIdentify(wsPort: wsPort, password: password)
        defer {
            task.cancel(with: .goingAway, reason: nil)
            session.finishTasksAndInvalidate()
        }
        return try await verifyCameraSourceInternal(task: task, sceneName: sceneName, inputName: inputName)
    }

    static func restartCameraSource(
        inputName: String,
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
            type: "TriggerMediaInputAction",
            data: [
                "inputName": inputName,
                "mediaAction": "OBS_WEBSOCKET_MEDIA_INPUT_ACTION_RESTART"
            ],
            id: "restart-only-1"
        )
        try assertSuccess(resp)
    }

    static func removeCamera(
        inputName: String,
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
            type: "RemoveInput",
            data: ["inputName": inputName],
            id: "remove-1"
        )
        try assertSuccess(resp)
    }

    static func addOrUpdateWebRtcCamera(
        sceneName: String,
        inputName: String,
        previousInputName: String? = nil,
        receiverUrl: String,
        width: Int = 1920,
        height: Int = 1080,
        wsPort: Int = 4455,
        password: String = ""
    ) async throws -> ObsMediaVerification {
        let (task, session) = try await connectAndIdentify(wsPort: wsPort, password: password)
        defer {
            task.cancel(with: .goingAway, reason: nil)
            session.finishTasksAndInvalidate()
        }

        try await ensureScene(task: task, sceneName: sceneName)

        let browserSettings: [String: Any] = [
            "url": receiverUrl,
            "width": width,
            "height": height,
            "fps": 60,
            "reroute_audio": true,
            "shutdown": false,
            "restart_when_active": false
        ]

        // If the camera was renamed after initial creation, rename/update existing input cleanly instead of duplicating.
        if let prev = previousInputName, !prev.isEmpty, prev != inputName {
            let prevCheck = try await sendRequest(task: task, type: "GetInputSettings", data: ["inputName": prev], id: "wprev-1")
            if ((prevCheck["requestStatus"] as? [String: Any])?["result"] as? Bool) == true {
                _ = try? await sendRequest(task: task, type: "SetInputName", data: ["inputName": prev, "newInputName": inputName], id: "wren-1")
            }
        }

        let checkResp = try await sendRequest(
            task: task,
            type: "GetInputSettings",
            data: ["inputName": inputName],
            id: "wcheck-1"
        )
        let exists = ((checkResp["requestStatus"] as? [String: Any])?["result"] as? Bool) == true

        if exists {
            let upd = try await sendRequest(
                task: task,
                type: "SetInputSettings",
                data: [
                    "inputName": inputName,
                    "inputSettings": browserSettings,
                    "overlay": true
                ],
                id: "wupd-1"
            )
            try assertSuccess(upd)
            try await ensureSceneItemAttachedAndEnabled(task: task, sceneName: sceneName, sourceName: inputName, fitToCanvas: true)
        } else {
            let crt = try await sendRequest(
                task: task,
                type: "CreateInput",
                data: [
                    "sceneName": sceneName,
                    "inputName": inputName,
                    "inputKind": "browser_source",
                    "inputSettings": browserSettings,
                    "sceneItemEnabled": true
                ],
                id: "wcrt-1"
            )
            try assertSuccess(crt)
            try await ensureSceneItemAttachedAndEnabled(task: task, sceneName: sceneName, sourceName: inputName, fitToCanvas: true)
        }

        return try await verifyCameraSourceInternal(
            task: task,
            sceneName: sceneName,
            inputName: inputName
        )
    }

    private static func ensureSceneItemAttachedAndEnabled(
        task: URLSessionWebSocketTask,
        sceneName: String,
        sourceName: String,
        fitToCanvas: Bool = false
    ) async throws {
        let listResp = try await sendRequest(
            task: task,
            type: "GetSceneItemList",
            data: ["sceneName": sceneName],
            id: "items-attach-1"
        )
        let items = ((listResp["responseData"] as? [String: Any])?["sceneItems"] as? [[String: Any]]) ?? []
        var targetItemId: Int? = nil
        if let existing = items.first(where: { ($0["sourceName"] as? String) == sourceName }) {
            let itemId = existing["sceneItemId"] as? Int
            targetItemId = itemId
            let enabled = (existing["sceneItemEnabled"] as? Bool) ?? true
            if !enabled, let itemId {
                _ = try? await sendRequest(
                    task: task,
                    type: "SetSceneItemEnabled",
                    data: [
                        "sceneName": sceneName,
                        "sceneItemId": itemId,
                        "sceneItemEnabled": true
                    ],
                    id: "enable-item-1"
                )
            }
        } else {
            let createItemResp = try await sendRequest(
                task: task,
                type: "CreateSceneItem",
                data: [
                    "sceneName": sceneName,
                    "sourceName": sourceName,
                    "sceneItemEnabled": true
                ],
                id: "create-item-1"
            )
            try assertSuccess(createItemResp)
            targetItemId = (createItemResp["responseData"] as? [String: Any])?["sceneItemId"] as? Int
        }
        if fitToCanvas, let itemId = targetItemId {
            _ = try? await sendRequest(
                task: task,
                type: "SetSceneItemTransform",
                data: [
                    "sceneName": sceneName,
                    "sceneItemId": itemId,
                    "sceneItemTransform": [
                        "boundsType": "OBS_BOUNDS_SCALE_INNER",
                        "boundsWidth": 1920.0,
                        "boundsHeight": 1080.0,
                        "boundsAlignment": 0,
                        "positionX": 0.0,
                        "positionY": 0.0
                    ]
                ],
                id: "fit-item-1"
            )
        }
    }

    private static func verifyCameraSourceInternal(
        task: URLSessionWebSocketTask,
        sceneName: String,
        inputName: String
    ) async throws -> ObsMediaVerification {
        let settingsResp = try await sendRequest(
            task: task,
            type: "GetInputSettings",
            data: ["inputName": inputName],
            id: "v-settings"
        )
        let inputExists = ((settingsResp["requestStatus"] as? [String: Any])?["result"] as? Bool) == true
        let settingsDict = (settingsResp["responseData"] as? [String: Any])?["inputSettings"] as? [String: Any]
        let configuredUrl = settingsDict?["input"] as? String ?? ""

        var attachedToScene = false
        var sceneItemEnabled = false
        if !sceneName.isEmpty {
            let itemsResp = try await sendRequest(
                task: task,
                type: "GetSceneItemList",
                data: ["sceneName": sceneName],
                id: "v-items"
            )
            let items = ((itemsResp["responseData"] as? [String: Any])?["sceneItems"] as? [[String: Any]]) ?? []
            if let match = items.first(where: { ($0["sourceName"] as? String) == inputName }) {
                attachedToScene = true
                sceneItemEnabled = (match["sceneItemEnabled"] as? Bool) ?? true
            }
        }

        let mediaResp = try await sendRequest(
            task: task,
            type: "GetMediaInputStatus",
            data: ["inputName": inputName],
            id: "v-media"
        )
        let mediaOk = ((mediaResp["requestStatus"] as? [String: Any])?["result"] as? Bool) == true
        let mediaState = mediaOk
            ? ((mediaResp["responseData"] as? [String: Any])?["mediaState"] as? String ?? "OBS_MEDIA_STATE_NONE")
            : "UNAVAILABLE"

        let shotResp = try await sendRequest(
            task: task,
            type: "GetSourceScreenshot",
            data: [
                "sourceName": inputName,
                "imageFormat": "png",
                "imageWidth": 160
            ],
            id: "v-shot"
        )
        var hasPng = false
        if ((shotResp["requestStatus"] as? [String: Any])?["result"] as? Bool) == true,
           let rawImg = (shotResp["responseData"] as? [String: Any])?["imageData"] as? String {
            let b64 = rawImg.replacingOccurrences(of: "data:image/png;base64,", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let data = Data(base64Encoded: b64) {
                hasPng = data.starts(with: [0x89, 0x50, 0x4E, 0x47])
            }
        }

        return ObsMediaVerification(
            inputExists: inputExists,
            attachedToScene: attachedToScene,
            sceneItemEnabled: sceneItemEnabled,
            mediaState: mediaState,
            hasNonBlankFrame: hasPng,
            configuredInputUrl: configuredUrl
        )
    }

    static func setStudioModeEnabled(_ enabled: Bool, wsPort: Int = 4455, password: String = "") async throws {
        let (task, session) = try await connectAndIdentify(wsPort: wsPort, password: password)
        defer { task.cancel(with: .goingAway, reason: nil); session.finishTasksAndInvalidate() }
        let resp = try await sendRequest(task: task, type: "SetStudioModeEnabled", data: ["studioModeEnabled": enabled], id: "stmode-1")
        try assertSuccess(resp)
    }

    static func setPreviewScene(_ sceneName: String, wsPort: Int = 4455, password: String = "") async throws {
        let (task, session) = try await connectAndIdentify(wsPort: wsPort, password: password)
        defer { task.cancel(with: .goingAway, reason: nil); session.finishTasksAndInvalidate() }
        let resp = try await sendRequest(task: task, type: "SetCurrentPreviewScene", data: ["sceneName": sceneName], id: "setprev-1")
        try assertSuccess(resp)
    }

    static func setProgramScene(_ sceneName: String, wsPort: Int = 4455, password: String = "") async throws {
        let (task, session) = try await connectAndIdentify(wsPort: wsPort, password: password)
        defer { task.cancel(with: .goingAway, reason: nil); session.finishTasksAndInvalidate() }
        let resp = try await sendRequest(task: task, type: "SetCurrentProgramScene", data: ["sceneName": sceneName], id: "setprog-1")
        try assertSuccess(resp)
    }

    static func triggerCut(toScene previewScene: String?, wsPort: Int = 4455, password: String = "") async throws {
        guard let target = previewScene, !target.isEmpty else {
            throw ObsWebSocketError.requestFailed("لا يوجد مشهد Preview محدد للانتقال")
        }
        try await setProgramScene(target, wsPort: wsPort, password: password)
    }

    static func triggerTransition(
        transitionName: String? = nil,
        durationMs: Int? = nil,
        wsPort: Int = 4455,
        password: String = ""
    ) async throws {
        let (task, session) = try await connectAndIdentify(wsPort: wsPort, password: password)
        defer { task.cancel(with: .goingAway, reason: nil); session.finishTasksAndInvalidate() }

        if let transitionName, !transitionName.isEmpty {
            let r1 = try await sendRequest(task: task, type: "SetCurrentSceneTransition", data: ["transitionName": transitionName], id: "tr-name")
            try assertSuccess(r1)
        }
        if let durationMs {
            let r2 = try await sendRequest(task: task, type: "SetCurrentSceneTransitionDuration", data: ["transitionDuration": durationMs], id: "tr-dur")
            try assertSuccess(r2)
        }
        let r3 = try await sendRequest(task: task, type: "TriggerStudioModeTransition", data: [:], id: "tr-go")
        try assertSuccess(r3)
    }

    static func setInputVolumeDb(inputName: String, db: Double, wsPort: Int = 4455, password: String = "") async throws {
        let (task, session) = try await connectAndIdentify(wsPort: wsPort, password: password)
        defer { task.cancel(with: .goingAway, reason: nil); session.finishTasksAndInvalidate() }
        let clamped = min(0.0, max(-100.0, db))
        let resp = try await sendRequest(task: task, type: "SetInputVolume", data: ["inputName": inputName, "inputVolumeDb": clamped], id: "svol-1")
        try assertSuccess(resp)
    }

    static func setInputMute(inputName: String, muted: Bool, wsPort: Int = 4455, password: String = "") async throws {
        let (task, session) = try await connectAndIdentify(wsPort: wsPort, password: password)
        defer { task.cancel(with: .goingAway, reason: nil); session.finishTasksAndInvalidate() }
        let resp = try await sendRequest(task: task, type: "SetInputMute", data: ["inputName": inputName, "inputMuted": muted], id: "smute-1")
        try assertSuccess(resp)
    }

    static func setInputAudioSyncOffset(inputName: String, offsetMs: Int, wsPort: Int = 4455, password: String = "") async throws {
        let (task, session) = try await connectAndIdentify(wsPort: wsPort, password: password)
        defer { task.cancel(with: .goingAway, reason: nil); session.finishTasksAndInvalidate() }
        let resp = try await sendRequest(
            task: task,
            type: "SetInputAudioSyncOffset",
            data: ["inputName": inputName, "inputAudioSyncOffset": offsetMs * 1_000_000],
            id: "ssync-1"
        )
        try assertSuccess(resp)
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

    private struct ObsHelloMetadata {
        let obsWebSocketVersion: String
        let rpcVersion: Int
    }

    private static func connectAndIdentify(
        wsPort: Int,
        password: String
    ) async throws -> (URLSessionWebSocketTask, URLSession) {
        let (pair, _) = try await connectAndIdentifyDetailed(wsPort: wsPort, password: password)
        return pair
    }

    private static func connectAndIdentifyDetailed(
        wsPort: Int,
        password: String
    ) async throws -> ((URLSessionWebSocketTask, URLSession), ObsHelloMetadata) {
        guard (1...65535).contains(wsPort),
              let url = URL(string: "ws://127.0.0.1:\(wsPort)") else {
            throw ObsWebSocketError.connectionFailed("منفذ OBS WebSocket غير صالح: \(wsPort)")
        }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.connectionProxyDictionary = [:]
        cfg.timeoutIntervalForRequest = 6
        cfg.timeoutIntervalForResource = 10
        let session = URLSession(configuration: cfg)
        let task = session.webSocketTask(with: url)
        task.resume()

        let hello: [String: Any]
        do {
            hello = try await receiveJsonWithTimeout(task: task, seconds: 5.0, port: wsPort)
        } catch let err as ObsWebSocketError {
            task.cancel(with: .goingAway, reason: nil)
            session.finishTasksAndInvalidate()
            throw err
        } catch {
            task.cancel(with: .goingAway, reason: nil)
            session.finishTasksAndInvalidate()
            throw classifyConnectError(error, port: wsPort)
        }

        guard (hello["op"] as? Int) == 0,
              let d = hello["d"] as? [String: Any] else {
            task.cancel(with: .goingAway, reason: nil)
            session.finishTasksAndInvalidate()
            throw ObsWebSocketError.connectionFailed("رد غير متوقع من OBS عند انتظار Hello")
        }

        let wsVer = d["obsWebSocketVersion"] as? String ?? "5.x"
        let rpcVer = d["rpcVersion"] as? Int ?? 1

        var identifyData: [String: Any] = ["rpcVersion": 1]
        if let auth = d["authentication"] as? [String: Any],
           let challenge = auth["challenge"] as? String,
           let salt = auth["salt"] as? String {
            guard !password.isEmpty else {
                task.cancel(with: .goingAway, reason: nil)
                session.finishTasksAndInvalidate()
                throw ObsWebSocketError.passwordRequired
            }
            identifyData["authentication"] = ObsAuthHelper.computeAuthResponse(
                password: password,
                salt: salt,
                challenge: challenge
            )
        }

        do {
            try await sendJson(task: task, payload: ["op": 1, "d": identifyData])
            let identified = try await receiveJsonWithTimeout(task: task, seconds: 5.0, port: wsPort)
            guard (identified["op"] as? Int) == 2 else {
                task.cancel(with: .goingAway, reason: nil)
                session.finishTasksAndInvalidate()
                throw ObsWebSocketError.authFailed
            }
        } catch let err as ObsWebSocketError {
            task.cancel(with: .goingAway, reason: nil)
            session.finishTasksAndInvalidate()
            throw err
        } catch {
            let code = task.closeCode.rawValue
            task.cancel(with: .goingAway, reason: nil)
            session.finishTasksAndInvalidate()
            if code == 4009 {
                throw ObsWebSocketError.authFailed
            }
            throw ObsWebSocketError.authFailed
        }

        return ((task, session), ObsHelloMetadata(obsWebSocketVersion: wsVer, rpcVersion: rpcVer))
    }

    private static func classifyConnectError(_ error: Error, port: Int) -> ObsWebSocketError {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain && (ns.code == NSURLErrorCannotConnectToHost || ns.code == NSURLErrorNetworkConnectionLost) {
            return .portClosed(port)
        }
        if ns.domain == NSPOSIXErrorDomain && (ns.code == Int(ECONNREFUSED) || ns.code == Int(ECONNRESET)) {
            return .portClosed(port)
        }
        return .portClosed(port)
    }

    private static func receiveJsonWithTimeout(
        task: URLSessionWebSocketTask,
        seconds: Double,
        port: Int
    ) async throws -> [String: Any] {
        try await withThrowingTaskGroup(of: [String: Any].self) { group in
            group.addTask {
                try await receiveJson(task: task)
            }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                throw ObsWebSocketError.timeout(port)
            }
            guard let first = try await group.next() else {
                throw ObsWebSocketError.timeout(port)
            }
            group.cancelAll()
            return first
        }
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
