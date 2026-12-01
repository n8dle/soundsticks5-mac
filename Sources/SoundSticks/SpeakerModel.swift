import Foundation
import Observation

/// UI-facing speaker state plus a serial, coalescing command queue.
/// Slider drags only keep the latest value per setting, so BLE never gets flooded.
@Observable
@MainActor
final class SpeakerModel {
    var state = DeviceState()
    var status: SpeakerConnection.Status = .idle
    var lastError: String?
    var isRefreshing = false

    @ObservationIgnored let connection = SpeakerConnection()

    private enum Item {
        case write(Data, ackFor: UInt8)
        case query(Data, response: UInt8)
    }

    @ObservationIgnored private var pending: [String: Item] = [:]
    @ObservationIgnored private var order: [String] = []
    @ObservationIgnored private var worker: Task<Void, Never>?

    init() {
        connection.onStatusChange = { [weak self] in self?.status = $0 }
        connection.onFrame = { [weak self] frame in
            // Ignore echoes while our own writes are in flight; they would make sliders jump.
            guard let self, self.worker == nil else { return }
            self.state.apply(frame)
        }
    }

    var isBusy: Bool { worker != nil }

    // MARK: Panel lifecycle

    func panelOpened() {
        guard !connection.keepAlive else { return }
        Log.info("Panel opened")
        connection.keepAlive = true
        Task { await refresh() }
    }

    func panelClosed() {
        guard connection.keepAlive else { return }
        Log.info("Panel closed")
        connection.keepAlive = false
    }

    /// Bluetooth name, read from the connection on refresh.
    private(set) var deviceName: String?

    func refresh() async {
        isRefreshing = true
        defer { isRefreshing = false }
        enqueue("q.light", .query(Command.queryLight, response: SS5.Cmd.lightState))
        enqueue("q.aggregate", .query(Command.queryAggregate, response: SS5.Cmd.aggregateState))
        enqueue("q.feedback", .query(Command.queryFeedback, response: SS5.Cmd.feedbackState))
        enqueue("q.autooff", .query(Command.queryAutoOff, response: SS5.Cmd.autoOffState))
        enqueue("q.eq", .query(Command.queryEQ, response: SS5.Cmd.eqState))
        await drain()
        if let name = connection.peripheralName, !name.isEmpty { deviceName = name }
    }

    /// Waits until every queued command has been sent.
    func drain() async {
        while let task = worker { await task.value }
    }

    /// Direct auto-off query used by the wake logic: (configured seconds, remaining seconds).
    func fetchAutoOff() async throws -> (configured: Int, remaining: Int) {
        let frame = try await connection.request(Command.queryAutoOff, timeout: 4) { $0.command == SS5.Cmd.autoOffState }
        state.apply(frame)
        return (state.autoOffConfigured ?? 0, state.autoOffRemaining ?? 0)
    }

    // MARK: Lights

    func setLightOn(_ on: Bool) {
        state.lightOn = on
        enqueue("light.power", .write(Command.lightPower(on), ackFor: SS5.Cmd.lightSet))
    }

    func setBrightness(_ value: Int) {
        state.brightness = value
        enqueue("light.brightness", .write(Command.brightness(value), ackFor: SS5.Cmd.lightSet))
    }

    func setSpeed(_ speed: LightSpeed) {
        state.speed = speed
        enqueue("light.speed", .write(Command.speed(speed), ackFor: SS5.Cmd.lightSet))
    }

    func selectTheme(_ theme: LightTheme) {
        let color = state.colors[theme] ?? theme.defaultColor
        state.theme = theme
        state.colors[theme] = color
        state.lightOn = true  // the speakers switch the lights on when a theme is sent
        enqueue("light.theme", .write(Command.themeColor(theme, color), ackFor: SS5.Cmd.lightSet))
    }

    func setColor(_ value: Int) {
        guard let theme = state.theme else { return }
        state.colors[theme] = value
        state.lightOn = true  // same theme command as selectTheme, which switches the lights on
        enqueue("light.theme", .write(Command.themeColor(theme, value), ackFor: SS5.Cmd.lightSet))
    }

    func resetColor() {
        guard let theme = state.theme else { return }
        state.colors[theme] = theme.defaultColor
        enqueue("light.theme", .write(Command.resetColor(theme), ackFor: SS5.Cmd.lightSet))
    }

    // MARK: Sound

    func setVolume(_ value: Int) {
        state.volume = value
        enqueue("volume", .write(Command.volume(value), ackFor: SS5.Cmd.aggregateSet))
    }

    func setEQ(band: Int, step: Int) {
        var steps = state.eqSteps ?? Array(repeating: 0, count: 7)
        steps[band] = step
        setEQ(steps)
    }

    func setEQ(_ steps: [Int]) {
        state.eqSteps = steps
        enqueue("eq", .write(Command.eq(steps), ackFor: SS5.Cmd.eqSet))
    }

    // MARK: Speaker settings

    func setFeedbackTone(_ on: Bool) {
        state.feedbackTone = on
        enqueue("feedback", .write(Command.feedbackTone(on), ackFor: SS5.Cmd.feedbackSet))
    }

    func setAutoOff(_ value: AutoOff) {
        state.autoOffConfigured = value.rawValue
        enqueue("autooff", .write(Command.autoOff(value), ackFor: SS5.Cmd.autoOffSet))
        enqueue("q.autooff", .query(Command.queryAutoOff, response: SS5.Cmd.autoOffState))
    }

    func rename(_ name: String) {
        guard let frame = Command.rename(name) else { return }
        deviceName = name
        enqueue("rename", .write(frame, ackFor: SS5.Cmd.rename))
    }

    // MARK: Queue

    private func enqueue(_ key: String, _ item: Item) {
        if pending[key] == nil { order.append(key) }
        pending[key] = item
        guard worker == nil else { return }
        worker = Task { @MainActor in
            while !order.isEmpty {
                let key = order.removeFirst()
                guard let item = pending.removeValue(forKey: key) else { continue }
                do {
                    try await perform(item)
                    lastError = nil
                } catch {
                    lastError = error.localizedDescription
                    Log.info("Command \(key) failed: \(error.localizedDescription)")
                    if case SpeakerError.notFound = error { pending.removeAll(); order.removeAll() }
                    if case SpeakerError.bluetoothOff = error { pending.removeAll(); order.removeAll() }
                    if case SpeakerError.unauthorized = error { pending.removeAll(); order.removeAll() }
                }
            }
            worker = nil
        }
    }

    private func perform(_ item: Item) async throws {
        switch item {
        case let .query(payload, response):
            let frame = try await connection.request(payload) { $0.command == response }
            state.apply(frame)
        case let .write(payload, cmd):
            let frame = try await connection.request(payload, timeout: 3) { frame in
                if frame.isAck(for: cmd) { return true }
                // Some settings answer with their new state instead of a generic ACK.
                return cmd == SS5.Cmd.feedbackSet && frame.command == SS5.Cmd.feedbackState
                    || cmd == SS5.Cmd.eqSet && frame.command == SS5.Cmd.eqState
            }
            if frame.command == SS5.Cmd.ack, frame.data[1] != 0 { throw SpeakerError.rejected(frame.data[1]) }
            if frame.command != SS5.Cmd.ack { state.apply(frame) }
        }
    }
}
