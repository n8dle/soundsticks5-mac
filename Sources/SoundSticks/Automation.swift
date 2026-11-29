import AppKit
import Foundation
import IOKit.pwr_mgt
import Observation

/// System sleep notifications via IOKit so sleep can be delayed briefly while lights are switched off.
final class PowerObserver {
    // iokit_common_msg() values (macros are not imported into Swift).
    private let canSystemSleep: UInt32 = 0xE000_0270
    private let systemWillSleep: UInt32 = 0xE000_0280

    var onWillSleep: ((@escaping () -> Void) -> Void)?
    private var rootPort: io_connect_t = 0
    private var notifyPort: IONotificationPortRef?
    private var notifier: io_object_t = 0

    func start() {
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        rootPort = IORegisterForSystemPower(refcon, &notifyPort, { refcon, _, messageType, argument in
            guard let refcon else { return }
            Unmanaged<PowerObserver>.fromOpaque(refcon).takeUnretainedValue().handle(messageType, argument)
        }, &notifier)
        guard rootPort != 0, let notifyPort else {
            Log.info("Power: IORegisterForSystemPower failed")
            return
        }
        IONotificationPortSetDispatchQueue(notifyPort, .main)
    }

    private func handle(_ type: UInt32, _ argument: UnsafeMutableRawPointer?) {
        let token = Int(bitPattern: argument)
        switch type {
        case canSystemSleep:
            IOAllowPowerChange(rootPort, token)
        case systemWillSleep:
            guard let onWillSleep else { IOAllowPowerChange(rootPort, token); return }
            var allowed = false
            let allow = { [rootPort] in
                guard !allowed else { return }
                allowed = true
                IOAllowPowerChange(rootPort, token)
            }
            onWillSleep(allow)
            DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: allow)  // never block sleep for long
        default:
            break
        }
    }
}

/// Wake chime on Mac start/wake, lights off on sleep, and lights following sunset/sunrise.
@Observable
@MainActor
final class Automation {
    private(set) var nextEventDescription = ""
    private(set) var todaySunrise: Date?
    private(set) var todaySunset: Date?
    var lastWakeNote = ""

    @ObservationIgnored private let model: SpeakerModel
    @ObservationIgnored private let prefs: Preferences
    @ObservationIgnored private let chime = ChimePlayer()
    @ObservationIgnored private let power = PowerObserver()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var wakeTask: Task<Void, Never>?
    /// Lights were switched off by us at sleep and should come back on wake (when no sun schedule applies).
    @ObservationIgnored private var restoreLightsOnWake = false

    init(model: SpeakerModel, prefs: Preferences) {
        self.model = model
        self.prefs = prefs
    }

    func start() {
        prefs.onScheduleChange = { [weak self] in self?.reschedule() }
        power.onWillSleep = { [weak self] allow in
            Task { @MainActor in
                await self?.handleWillSleep()
                allow()
            }
        }
        power.start()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.runWakeSequence(reason: "Mac woke up", delay: 2) }
        }
        NotificationCenter.default.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reschedule() }
        }
        reschedule()
        runWakeSequence(reason: "app started", delay: 1)
    }

    // MARK: Sleep / wake

    private func handleWillSleep() async {
        wakeTask?.cancel()
        guard prefs.lightsOffOnSleep else { return }
        Log.info("Sleep: switching lights off")
        restoreLightsOnWake = model.state.lightOn ?? true
        model.setLightOn(false)
        await model.drain()
        model.connection.disconnect()
    }

    func runWakeSequence(reason: String, delay: TimeInterval) {
        wakeTask?.cancel()
        wakeTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            Log.info("Wake sequence: \(reason)")
            if prefs.wakeChimeEnabled {
                var asleep = true
                do {
                    let autoOff = try await model.fetchAutoOff()
                    // "Never" reports 0/0; otherwise 0 seconds left means the speakers went to standby.
                    asleep = autoOff.configured != 0 && autoOff.remaining == 0
                    Log.info("Wake: auto-off configured=\(autoOff.configured) remaining=\(autoOff.remaining)")
                } catch {
                    Log.info("Wake: state unknown (\(error.localizedDescription)), playing chime anyway")
                }
                guard !Task.isCancelled else { return }
                if asleep {
                    await playChime()
                    lastWakeNote = "Woke speakers (\(reason)) at \(Date().formatted(date: .omitted, time: .shortened))"
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                } else {
                    lastWakeNote = "Speakers already awake (\(reason)) at \(Date().formatted(date: .omitted, time: .shortened))"
                }
            }
            guard !Task.isCancelled else { return }
            reschedule()
            applySunState(reason: reason)
        }
    }

    func playChime() async {
        await chime.play(deviceUID: prefs.chimeDeviceUID, frequency: prefs.chimeFrequency,
                         levelDB: prefs.chimeLevelDB, duration: prefs.chimeDuration)
    }

    // MARK: Sun schedule

    /// nil when the schedule is off or no location is set.
    func lightsShouldBeOn(at date: Date = Date()) -> Bool? {
        guard prefs.sunScheduleEnabled, let lat = prefs.latitude, let lon = prefs.longitude else { return nil }
        guard let rise = SunCalculator.time(of: .sunrise, on: date, latitude: lat, longitude: lon),
              let set = SunCalculator.time(of: .sunset, on: date, latitude: lat, longitude: lon) else { return nil }
        let on = set.addingTimeInterval(Double(prefs.sunsetOffsetMinutes) * 60)
        let off = rise.addingTimeInterval(Double(prefs.sunriseOffsetMinutes) * 60)
        return date >= on || date < off
    }

    private func applySunState(reason: String) {
        guard let on = lightsShouldBeOn() else {
            if restoreLightsOnWake {
                restoreLightsOnWake = false
                model.setLightOn(true)
            }
            return
        }
        restoreLightsOnWake = false
        Log.info("Sun schedule (\(reason)): lights \(on ? "on" : "off")")
        model.setLightOn(on)
    }

    func reschedule() {
        timer?.invalidate()
        timer = nil
        guard prefs.sunScheduleEnabled, let lat = prefs.latitude, let lon = prefs.longitude else {
            todaySunrise = nil
            todaySunset = nil
            nextEventDescription = prefs.sunScheduleEnabled ? "Set your location to enable" : "Off"
            return
        }
        let now = Date()
        todaySunrise = SunCalculator.time(of: .sunrise, on: now, latitude: lat, longitude: lon)
        todaySunset = SunCalculator.time(of: .sunset, on: now, latitude: lat, longitude: lon)

        var events: [(Date, Bool)] = []
        for offset in 0...2 {
            guard let day = Calendar.current.date(byAdding: .day, value: offset, to: now) else { continue }
            if let r = SunCalculator.time(of: .sunrise, on: day, latitude: lat, longitude: lon) {
                events.append((r.addingTimeInterval(Double(prefs.sunriseOffsetMinutes) * 60), false))
            }
            if let s = SunCalculator.time(of: .sunset, on: day, latitude: lat, longitude: lon) {
                events.append((s.addingTimeInterval(Double(prefs.sunsetOffsetMinutes) * 60), true))
            }
        }
        guard let next = events.filter({ $0.0 > now }).min(by: { $0.0 < $1.0 }) else {
            nextEventDescription = "No sunrise/sunset soon"
            return
        }
        let time = next.0.formatted(date: Calendar.current.isDateInToday(next.0) ? .omitted : .abbreviated, time: .shortened)
        nextEventDescription = next.1 ? "Lights on at \(time)" : "Lights off at \(time)"
        let t = Timer(fire: next.0.addingTimeInterval(1), interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.applySunState(reason: next.1 ? "sunset" : "sunrise")
                self?.reschedule()
            }
        }
        t.tolerance = 30
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
}
