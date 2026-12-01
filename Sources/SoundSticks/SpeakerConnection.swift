import CoreBluetooth
import Foundation

enum SpeakerError: LocalizedError {
    case bluetoothOff, unauthorized, notFound, timeout, disconnected, serviceMissing, rejected(UInt8)

    var errorDescription: String? {
        switch self {
        case .bluetoothOff: "Bluetooth is off"
        case .unauthorized: "Bluetooth access is not allowed (System Settings → Privacy & Security → Bluetooth)"
        case .notFound: "Speakers not found. Is another device (phone app) connected to them?"
        case .timeout: "Speakers did not respond"
        case .disconnected: "Connection lost"
        case .serviceMissing: "Device is not a SoundSticks 5"
        case .rejected(let code): "Speakers rejected the command (code \(code))"
        }
    }
}

/// One-shot awaitable slot with timeout, used for CoreBluetooth delegate steps.
@MainActor
final class Waiter<T> {
    private var continuation: CheckedContinuation<T, Error>?
    private var generation = 0

    func wait(timeout: TimeInterval) async throws -> T {
        fail(SpeakerError.timeout)
        generation += 1
        let gen = generation
        return try await withCheckedThrowingContinuation { c in
            continuation = c
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                guard let self, self.generation == gen else { return }
                self.fail(SpeakerError.timeout)
            }
        }
    }

    func resolve(_ value: T) {
        let c = continuation
        continuation = nil
        c?.resume(returning: value)
    }

    func fail(_ error: Error) {
        let c = continuation
        continuation = nil
        c?.resume(throwing: error)
    }
}

/// On-demand BLE link to the speakers. Connects only when a command is sent and
/// disconnects after a short idle period, so the speakers stay free and the app stays idle.
@MainActor
final class SpeakerConnection: NSObject {
    enum Status: Equatable {
        case idle, searching, connecting, connected
        case unavailable(String)
    }

    private(set) var status: Status = .idle {
        didSet { if status != oldValue { onStatusChange?(status) } }
    }
    var onStatusChange: ((Status) -> Void)?
    /// Unsolicited and solicited notifications, after request waiters were served.
    var onFrame: ((Frame) -> Void)?

    /// While true (control panel visible) the link is not dropped on idle.
    var keepAlive = false {
        didSet { keepAlive ? cancelIdle() : scheduleIdle() }
    }
    var idleTimeout: TimeInterval = 12

    private lazy var central = CBCentralManager(delegate: self, queue: .main)
    private let serviceID = CBUUID(string: SS5.serviceUUID)
    private let commandID = CBUUID(string: SS5.commandUUID)
    private let notifyID = CBUUID(string: SS5.notifyUUID)

    private var peripheral: CBPeripheral?
    /// Bluetooth name of the connected speakers, when the system knows it.
    var peripheralName: String? { peripheral?.name }
    private var commandChar: CBCharacteristic?
    private var reassembler = FrameReassembler()
    private var connectTask: Task<Void, Error>?
    private var idleWork: DispatchWorkItem?

    private let poweredOn = Waiter<Void>()
    private let didConnect = Waiter<Void>()
    private let servicesFound = Waiter<Void>()
    private let characteristicsFound = Waiter<Void>()
    private let notifying = Waiter<Void>()
    private var discovered: [UUID: (peripheral: CBPeripheral, score: Int)] = [:]
    private var frameWaiters: [UUID: (match: (Frame) -> Bool, continuation: CheckedContinuation<Frame, Error>)] = [:]

    var isReady: Bool { status == .connected && commandChar != nil && peripheral?.state == .connected }

    // MARK: Public API

    func ensureConnected() async throws {
        if isReady { return }
        if let task = connectTask { return try await task.value }
        let task = Task { @MainActor in try await self.establish() }
        connectTask = task
        defer { connectTask = nil }
        do {
            try await task.value
        } catch {
            status = .unavailable(error.localizedDescription)
            throw error
        }
    }

    /// Sends a frame and waits for the first notification that satisfies `match`.
    func request(_ payload: Data, timeout: TimeInterval = 4, until match: @escaping (Frame) -> Bool) async throws -> Frame {
        try await ensureConnected()
        guard let p = peripheral, let c = commandChar else { throw SpeakerError.disconnected }
        cancelIdle()
        defer { scheduleIdle() }
        let id = UUID()
        return try await withCheckedThrowingContinuation { continuation in
            frameWaiters[id] = (match, continuation)
            write(payload, to: p, characteristic: c)
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                self?.frameWaiters.removeValue(forKey: id)?.continuation.resume(throwing: SpeakerError.timeout)
            }
        }
    }

    func disconnect() {
        cancelIdle()
        if let p = peripheral { central.cancelPeripheralConnection(p) }
    }

    // MARK: Connection flow

    private func waitPoweredOn() async throws {
        switch central.state {
        case .poweredOn: return
        case .poweredOff: throw SpeakerError.bluetoothOff
        case .unauthorized: throw SpeakerError.unauthorized
        default: try await poweredOn.wait(timeout: 30)  // first launch may show the permission prompt
        }
    }

    private func establish() async throws {
        try await waitPoweredOn()
        status = .searching
        var tried = Set<UUID>()

        for p in central.retrieveConnectedPeripherals(withServices: [serviceID]) {
            tried.insert(p.identifier)
            if try await attempt(p) { return }
        }

        discovered.removeAll()
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        defer { if central.isScanning { central.stopScan() } }
        let start = Date()
        while Date().timeIntervalSince(start) < 15 {
            let elapsed = Date().timeIntervalSince(start)
            let best = discovered.values
                .filter { !tried.contains($0.peripheral.identifier) }
                .max { $0.score < $1.score }
            // Named/Harman adverts are tried right away; anonymous standby adverts after a short wait.
            if let best, best.score >= 2 || elapsed > 3 {
                tried.insert(best.peripheral.identifier)
                if try await attempt(best.peripheral) { return }
                status = .searching
                continue
            }
            try await Task.sleep(nanoseconds: 200_000_000)
        }
        throw SpeakerError.notFound
    }

    private func attempt(_ p: CBPeripheral) async throws -> Bool {
        status = .connecting
        peripheral = p
        p.delegate = self
        Log.info("BLE: connecting to \(p.identifier.uuidString.prefix(8)) name=\(p.name ?? "-")")
        do {
            if p.state != .connected {
                central.connect(p)
                try await didConnect.wait(timeout: 8)
            }
            p.discoverServices([serviceID])
            try await servicesFound.wait(timeout: 6)
            guard let service = p.services?.first(where: { $0.uuid == serviceID }) else { throw SpeakerError.serviceMissing }
            p.discoverCharacteristics([commandID, notifyID], for: service)
            try await characteristicsFound.wait(timeout: 6)
            guard let cmd = service.characteristics?.first(where: { $0.uuid == commandID }),
                  let notify = service.characteristics?.first(where: { $0.uuid == notifyID })
            else { throw SpeakerError.serviceMissing }
            commandChar = cmd
            p.setNotifyValue(true, for: notify)
            try await notifying.wait(timeout: 6)
            reassembler.reset()
            status = .connected
            Log.info("BLE: connected, max write \(p.maximumWriteValueLength(for: .withoutResponse))")
            scheduleIdle()
            return true
        } catch {
            Log.info("BLE: attempt failed: \(error.localizedDescription)")
            central.cancelPeripheralConnection(p)
            peripheral = nil
            commandChar = nil
            if case SpeakerError.bluetoothOff = error { throw error }
            if case SpeakerError.unauthorized = error { throw error }
            return false
        }
    }

    private func write(_ payload: Data, to p: CBPeripheral, characteristic c: CBCharacteristic) {
        let fits = payload.count <= p.maximumWriteValueLength(for: .withoutResponse)
        let type: CBCharacteristicWriteType = c.properties.contains(.writeWithoutResponse) && fits ? .withoutResponse : .withResponse
        p.writeValue(payload, for: c, type: type)
    }

    private func scheduleIdle() {
        cancelIdle()
        guard !keepAlive, frameWaiters.isEmpty, peripheral != nil else { return }
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self, !self.keepAlive, self.frameWaiters.isEmpty else { return }
                Log.info("BLE: idle disconnect")
                self.disconnect()
            }
        }
        idleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + idleTimeout, execute: work)
    }

    private func cancelIdle() {
        idleWork?.cancel()
        idleWork = nil
    }

    private func handleDisconnect(error: Error?) {
        Log.info("BLE: disconnected \(error?.localizedDescription ?? "")")
        peripheral = nil
        commandChar = nil
        cancelIdle()
        for (_, w) in frameWaiters { w.continuation.resume(throwing: SpeakerError.disconnected) }
        frameWaiters.removeAll()
        for w in [didConnect, servicesFound, characteristicsFound, notifying] { w.fail(SpeakerError.disconnected) }
        if connectTask == nil { status = .idle }
    }

    private func dispatch(_ frame: Frame) {
        for (id, w) in frameWaiters where w.match(frame) {
            frameWaiters.removeValue(forKey: id)
            w.continuation.resume(returning: frame)
        }
        onFrame?(frame)
    }

    fileprivate static func score(name: String?, advertisement: [String: Any]) -> Int {
        let uuids = (advertisement[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []).map(\.uuidString)
        let serviceData = advertisement[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data] ?? [:]
        let localName = advertisement[CBAdvertisementDataLocalNameKey] as? String ?? name ?? ""
        if uuids.contains(SS5.serviceUUID) { return 3 }
        let harman = uuids.contains(SS5.harmanAdvertUUID) || serviceData.keys.contains(CBUUID(string: SS5.harmanAdvertUUID))
        if localName.localizedCaseInsensitiveContains("soundsticks") { return harman ? 3 : 2 }
        if harman { return 2 }
        if localName.isEmpty, serviceData[CBUUID(string: SS5.fastPairUUID)] == Data([0, 0]) { return 1 }
        return 0
    }
}

// MARK: - CoreBluetooth delegates (callbacks arrive on the main queue)

extension SpeakerConnection: CBCentralManagerDelegate, CBPeripheralDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated {
            Log.info("BLE: central state \(central.state.rawValue)")
            switch central.state {
            case .poweredOn: poweredOn.resolve(())
            case .poweredOff:
                poweredOn.fail(SpeakerError.bluetoothOff)
                status = .unavailable(SpeakerError.bluetoothOff.localizedDescription)
            case .unauthorized:
                poweredOn.fail(SpeakerError.unauthorized)
                status = .unavailable(SpeakerError.unauthorized.localizedDescription)
            default: break
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        MainActor.assumeIsolated {
            let score = Self.score(name: peripheral.name, advertisement: advertisementData)
            guard score > 0 else { return }
            if discovered[peripheral.identifier] == nil {
                Log.info("BLE: candidate \(peripheral.identifier.uuidString.prefix(8)) score=\(score) rssi=\(RSSI)")
            }
            discovered[peripheral.identifier] = (peripheral, max(score, discovered[peripheral.identifier]?.score ?? 0))
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated { didConnect.resolve(()) }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated { didConnect.fail(error ?? SpeakerError.disconnected) }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            guard peripheral.identifier == self.peripheral?.identifier else { return }
            handleDisconnect(error: error)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated { error.map { servicesFound.fail($0) } ?? servicesFound.resolve(()) }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        MainActor.assumeIsolated { error.map { characteristicsFound.fail($0) } ?? characteristicsFound.resolve(()) }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            if let error { notifying.fail(error) } else if characteristic.isNotifying { notifying.resolve(()) }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            guard error == nil, let value = characteristic.value else { return }
            for frame in reassembler.append(value) { dispatch(frame) }
        }
    }
}
