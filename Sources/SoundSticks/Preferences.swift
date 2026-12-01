import Foundation
import Observation

/// App settings persisted in UserDefaults.
@Observable
@MainActor
final class Preferences {
    private let d = UserDefaults.standard

    // Sun schedule
    var sunScheduleEnabled: Bool { didSet { d.set(sunScheduleEnabled, forKey: "sunScheduleEnabled"); changed() } }
    var latitude: Double? { didSet { d.set(latitude, forKey: "latitude"); changed() } }
    var longitude: Double? { didSet { d.set(longitude, forKey: "longitude"); changed() } }
    var sunsetOffsetMinutes: Int { didSet { d.set(sunsetOffsetMinutes, forKey: "sunsetOffset"); changed() } }
    var sunriseOffsetMinutes: Int { didSet { d.set(sunriseOffsetMinutes, forKey: "sunriseOffset"); changed() } }

    // Sleep / wake
    var lightsOffOnSleep: Bool { didSet { d.set(lightsOffOnSleep, forKey: "lightsOffOnSleep") } }
    var wakeChimeEnabled: Bool { didSet { d.set(wakeChimeEnabled, forKey: "wakeChimeEnabled") } }
    /// After waking at the lock screen, do nothing until the password is entered.
    var waitForUnlock: Bool { didSet { d.set(waitForUnlock, forKey: "waitForUnlock") } }
    /// CoreAudio device UID, "" = automatic (headphone jack, else system default).
    var chimeDeviceUID: String { didSet { d.set(chimeDeviceUID, forKey: "chimeDeviceUID") } }
    var chimeFrequency: Double { didSet { d.set(chimeFrequency, forKey: "chimeFrequency") } }
    var chimeLevelDB: Double { didSet { d.set(chimeLevelDB, forKey: "chimeLevelDB") } }
    var chimeDuration: Double { didSet { d.set(chimeDuration, forKey: "chimeDuration") } }

    @ObservationIgnored var onScheduleChange: (() -> Void)?

    init() {
        d.register(defaults: [
            "sunScheduleEnabled": true,
            "sunsetOffset": 0,
            "sunriseOffset": 0,
            "lightsOffOnSleep": true,
            "wakeChimeEnabled": true,
            "waitForUnlock": true,
            "chimeDeviceUID": "",
            "chimeFrequency": 60.0,
            "chimeLevelDB": -13.0,
            "chimeDuration": 3.0,
        ])
        sunScheduleEnabled = d.bool(forKey: "sunScheduleEnabled")
        latitude = d.object(forKey: "latitude") as? Double
        longitude = d.object(forKey: "longitude") as? Double
        sunsetOffsetMinutes = d.integer(forKey: "sunsetOffset")
        sunriseOffsetMinutes = d.integer(forKey: "sunriseOffset")
        lightsOffOnSleep = d.bool(forKey: "lightsOffOnSleep")
        wakeChimeEnabled = d.bool(forKey: "wakeChimeEnabled")
        waitForUnlock = d.bool(forKey: "waitForUnlock")
        chimeDeviceUID = d.string(forKey: "chimeDeviceUID") ?? ""
        chimeFrequency = d.double(forKey: "chimeFrequency")
        chimeLevelDB = d.double(forKey: "chimeLevelDB")
        chimeDuration = d.double(forKey: "chimeDuration")
    }

    private func changed() { onScheduleChange?() }
}
