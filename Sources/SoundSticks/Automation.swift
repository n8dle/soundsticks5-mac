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
    /// When the Mac last went to sleep; used to tell how long the speakers were left without audio.
    @ObservationIgnored private var sleptAt: Date?
    /// Woke up at the lock screen; the wake sequence waits until the password is entered.
    @ObservationIgnored private var wakePendingUnlock = false
    /// From sleep until the full wake. Background (dark) wakes in between still run our timers.
    @ObservationIgnored private var isAsleep = false

    init(model: SpeakerModel, prefs: Preferences) {
        self.model = model
        self.prefs = prefs
    }

    func start() {
        prefs.onScheduleChange = { [weak self] in self?.reschedule() }
        power.onWillSleep = { [weak self] allow in
            Task { @MainActor in
                self?.sleptAt = Date()
                self?.isAsleep = true
                await self?.handleWillSleep()
                allow()
            }
        }
        power.start()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.isAsleep = false
                // Nothing happens at the lock screen: the password field gets the Mac to itself.
                if self.prefs.waitForUnlock, Self.isSessionLocked() {
                    Log.info("Wake: waiting for login")
                    self.wakeTask?.cancel()
                    self.wakePendingUnlock = true
                    return
                }
                self.finishWake(reason: "Mac woke up", delay: 2)
            }
        }
        DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.wakePendingUnlock else { return }
                self.wakePendingUnlock = false
                self.finishWake(reason: "unlocked after wake", delay: 1)
            }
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

    /// Wake sequence after sleep. Time spent at the lock screen counts as sleep: nothing played meanwhile.
    private func finishWake(reason: String, delay: TimeInterval) {
        wakePendingUnlock = false
        let sleptFor = sleptAt.map { Date().timeIntervalSince($0) }
        sleptAt = nil
        runWakeSequence(reason: reason, delay: delay, sleptFor: sleptFor)
    }

    static func isSessionLocked() -> Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (session["CGSSessionScreenIsLocked"] as? Bool) ?? false
    }

    /// - Parameter sleptFor: how long the Mac slept, when known (wake from sleep).
    func runWakeSequence(reason: String, delay: TimeInterval, sleptFor: TimeInterval? = nil) {
        wakeTask?.cancel()
        wakeTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            Log.info("Wake sequence: \(reason)")
            if prefs.wakeChimeEnabled {
                var asleep = true
                do {
                    let autoOff = try await model.fetchAutoOff()
                    asleep = Self.speakersAsleep(configured: autoOff.configured, remaining: autoOff.remaining, sleptFor: sleptFor)
                    let slept = sleptFor.map { " slept=\(Int($0))s" } ?? ""
                    Log.info("Wake: auto-off configured=\(autoOff.configured) remaining=\(autoOff.remaining)\(slept) -> \(asleep ? "asleep" : "awake")")
                } catch {
                    Log.info("Wake: state unknown (\(error.localizedDescription)), playing chime anyway")
                }
                guard !Task.isCancelled else { return }
                if asleep {
                    await playChime()
                    lastWakeNote = "\(Date().formatted(date: .omitted, time: .shortened)) · woke speakers (\(reason))"
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                } else {
                    lastWakeNote = "\(Date().formatted(date: .omitted, time: .shortened)) · already awake (\(reason))"
                }
            }
            guard !Task.isCancelled else { return }
            reschedule()
            applySunState(reason: reason)
        }
    }

    /// "Never" reports 0/0. Otherwise the speakers are in standby when:
    /// - 0 seconds are left;
    /// - more seconds are left than configured — seen after a long standby (e.g. 6774 of 3600), not a countdown;
    /// - the Mac slept longer than the auto-off time: nothing played meanwhile, so the timer must have run out.
    static func speakersAsleep(configured: Int, remaining: Int, sleptFor: TimeInterval?) -> Bool {
        guard configured != 0 else { return false }
        if remaining == 0 || remaining > configured { return true }
        if let sleptFor, sleptFor >= Double(configured) { return true }
        return false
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
        nextEventDescription = next.1 ? "Turns on at \(time)" : "Turns off at \(time)"
        let t = Timer(fire: next.0.addingTimeInterval(1), interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                // A background wake of a sleeping Mac must not switch on the lights we switched off
                // for sleep; the full wake applies the schedule instead.
                if !(next.1 && self.isAsleep && self.prefs.lightsOffOnSleep) {
                    self.applySunState(reason: next.1 ? "sunset" : "sunrise")
                }
                self.reschedule()
            }
        }
        t.tolerance = 30
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
}
