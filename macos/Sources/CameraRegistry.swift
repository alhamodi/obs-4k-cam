import Foundation

final class RemoteCommandQueue: @unchecked Sendable {
    private let lock = NSLock()
    private var nextId: Int = 1
    private var pendingByDeviceId: [String: RemoteOperatorCommand] = [:]

    @discardableResult
    func enqueue(deviceId: String, payload: String, now: Date = Date()) -> RemoteOperatorCommand {
        lock.lock()
        defer { lock.unlock() }
        let id = nextId
        nextId += 1
        let cmd = RemoteOperatorCommand(id: id, payload: payload, createdAt: now)
        pendingByDeviceId[deviceId] = cmd
        return cmd
    }

    func activeCommand(forDeviceId deviceId: String, now: Date = Date(), ttlSeconds: TimeInterval = 8.0) -> RemoteOperatorCommand? {
        lock.lock()
        defer { lock.unlock() }
        guard let cmd = pendingByDeviceId[deviceId] else { return nil }
        if now.timeIntervalSince(cmd.createdAt) > ttlSeconds {
            pendingByDeviceId.removeValue(forKey: deviceId)
            return nil
        }
        return cmd
    }

    func clear(deviceId: String) {
        lock.lock()
        pendingByDeviceId.removeValue(forKey: deviceId)
        lock.unlock()
    }
}

enum CameraRegistryEngine {
    static let minSlots = 4
    static let maxSlots = 8

    static func defaultSlots(count: Int = 4, latencyMs: Int = 50) -> [CameraSlot] {
        let clamped = min(maxSlots, max(minSlots, count))
        return (1...clamped).map { num in
            CameraSlot(
                id: "cam-\(num)",
                slotNumber: num,
                customName: "Camera \(num)",
                srtPort: 9000 + (num - 1) * 2,
                latencyMs: latencyMs,
                assignedDeviceId: nil,
                device: nil,
                tally: .none,
                audio: AudioChannelState(),
                telemetryHistory: [],
                previewMode: .obsLiveFrame,
                streamUrlOverride: nil
            )
        }
    }

    static func addSlot(to slots: [CameraSlot], latencyMs: Int = 50) -> [CameraSlot] {
        guard slots.count < maxSlots else { return slots }
        let nextNum = (slots.map(\.slotNumber).max() ?? 0) + 1
        let usedPorts = Set(slots.map(\.srtPort))
        let nextPort = MultiCamPortAllocator.nextAvailablePort(basePort: 9000, usedPorts: usedPorts)
        var updated = slots
        updated.append(
            CameraSlot(
                id: "cam-\(nextNum)",
                slotNumber: nextNum,
                customName: "Camera \(nextNum)",
                srtPort: nextPort,
                latencyMs: latencyMs,
                assignedDeviceId: nil,
                device: nil,
                tally: .none,
                audio: AudioChannelState(),
                telemetryHistory: [],
                previewMode: .obsLiveFrame,
                streamUrlOverride: nil
            )
        )
        return updated
    }

    static func removeLastEmptyOrExcessSlot(from slots: [CameraSlot]) -> [CameraSlot] {
        guard slots.count > minSlots else { return slots }
        var updated = slots
        updated.removeLast()
        return updated
    }

    /// Assigns an incoming real heartbeat device to its matching slot, creating up to 8 slots if needed.
    @discardableResult
    static func ingestHeartbeat(_ device: ConnectedDevice, into slots: inout [CameraSlot], now: Date = Date()) -> Int? {
        // 1. Existing explicit binding by fixed deviceId
        if let idx = slots.firstIndex(where: { $0.assignedDeviceId == device.id }) {
            applyDeviceUpdate(device, to: &slots[idx], now: now)
            return idx
        }
        // 2. Match unassigned slot by SRT port
        if let idx = slots.firstIndex(where: { $0.assignedDeviceId == nil && $0.srtPort == device.srtPort }) {
            slots[idx].assignedDeviceId = device.id
            applyDeviceUpdate(device, to: &slots[idx], now: now)
            return idx
        }
        // 3. First unassigned idle slot
        if let idx = slots.firstIndex(where: { $0.assignedDeviceId == nil && $0.device == nil }) {
            slots[idx].assignedDeviceId = device.id
            applyDeviceUpdate(device, to: &slots[idx], now: now)
            return idx
        }
        // 4. Expand up to 8 cameras automatically
        if slots.count < maxSlots {
            slots = addSlot(to: slots)
            let idx = slots.count - 1
            slots[idx].assignedDeviceId = device.id
            applyDeviceUpdate(device, to: &slots[idx], now: now)
            return idx
        }
        return nil
    }

    private static func applyDeviceUpdate(_ device: ConnectedDevice, to slot: inout CameraSlot, now: Date) {
        slot.device = device
        slot.diagnostics.networkStatus = "Wi-Fi / LAN (\(device.ip))"
        slot.diagnostics.rttMs = device.rttMs
        slot.diagnostics.relayPort = slot.relayPort
        slot.diagnostics.effectiveObsInputUrl = slot.effectiveObsInputUrl
        if slot.connectionState == .disconnected {
            slot.connectionState = .discovered
        }
        slot.audio.liveLevelDb = device.audioDb
        if device.audioDb > -55 {
            slot.audio.lastAudibleAt = now
        }
        slot.audio.dropoutDetected = slot.audio.computeDropout(
            isLive: slot.connectionState == .live,
            remoteMuted: device.audioMuted,
            now: now
        )
        let point = TelemetryPoint(
            timestamp: now,
            mbps: device.mbps,
            fps: device.fps,
            rttMs: device.rttMs
        )
        slot.telemetryHistory.append(point)
        if slot.telemetryHistory.count > 60 {
            slot.telemetryHistory.removeFirst(slot.telemetryHistory.count - 60)
        }
    }

    static func expireStaleDevices(
        in slots: inout [CameraSlot],
        now: Date = Date(),
        timeoutSeconds: TimeInterval = 10.0
    ) -> [ConnectedDevice] {
        var expired: [ConnectedDevice] = []
        for idx in slots.indices {
            if let dev = slots[idx].device,
               now.timeIntervalSince(dev.lastSeen) > timeoutSeconds {
                expired.append(dev)
                slots[idx].device = nil
                slots[idx].audio.dropoutDetected = false
                slots[idx].diagnostics.networkStatus = "Heartbeat Timeout (>10s)"
            }
        }
        return expired
    }
}
