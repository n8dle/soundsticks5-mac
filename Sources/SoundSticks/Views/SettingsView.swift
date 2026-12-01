import ServiceManagement
import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            SpeakerSettings().tabItem { Label("Speakers", systemImage: "hifispeaker.2") }
            AutomationSettings().tabItem { Label("Automation", systemImage: "sun.horizon") }
            GeneralSettings().tabItem { Label("General", systemImage: "gearshape") }
        }
        .frame(width: 480, height: 600)
    }
}

// MARK: - Speakers

private struct SpeakerSettings: View {
    @Environment(SpeakerModel.self) private var model
    @State private var newName = ""

    private var trimmedName: String { newName.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        Form {
            Section {
                Picker("Auto-off", selection: Binding(
                    get: { AutoOff(rawValue: model.state.autoOffConfigured ?? 600) ?? .tenMinutes },
                    set: { model.setAutoOff($0) })) {
                    ForEach(AutoOff.allCases) { Text($0.name).tag($0) }
                }
                .disabled(model.state.autoOffConfigured == nil)
                .settingsRow()
                if let remaining = model.state.autoOffRemaining, let configured = model.state.autoOffConfigured, configured > 0 {
                    LabeledContent("Standby in", value: remaining == 0 ? "In standby" : Duration.seconds(remaining).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated)))
                        .settingsRow()
                }
                Toggle("Feedback tone", isOn: Binding(get: { model.state.feedbackTone ?? false },
                                                      set: { model.setFeedbackTone($0) }))
                    .disabled(model.state.feedbackTone == nil)
                    .settingsRow()
            } footer: {
                Text("Standby after this much silence. 10 minutes works well with “Wake speakers with Mac”.")
            }

            Section {
                LabeledContent("Name") {
                    HStack {
                        TextField("Name", text: $newName, prompt: Text(model.deviceName ?? "SoundSticks"))
                            .labelsHidden()
                            .multilineTextAlignment(.trailing)
                            .onSubmit(rename)
                        Button("Rename", action: rename)
                            .disabled(trimmedName.isEmpty || trimmedName == model.deviceName)
                    }
                }
                .labeledContentStyle(.centeredRow)
                .settingsRow()
                if let error = model.lastError {
                    Text(error).foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            if newName.isEmpty { newName = model.deviceName ?? "" }
            if model.state.autoOffConfigured == nil { Task { await model.refresh() } }
        }
        .onChange(of: model.deviceName) { _, name in
            if newName.isEmpty, let name { newName = name }
        }
    }

    private func rename() {
        guard !trimmedName.isEmpty, trimmedName != model.deviceName else { return }
        model.rename(trimmedName)
    }
}

// MARK: - Automation

private struct AutomationSettings: View {
    @Environment(Preferences.self) private var prefs
    @Environment(Automation.self) private var automation
    @State private var latText = ""
    @State private var lonText = ""
    @State private var locating = false
    @State private var locationError: String?
    @State private var devices: [AudioOutputDevice] = []
    @State private var testing = false

    var body: some View {
        @Bindable var prefs = prefs
        Form {
            Section {
                Toggle("Lights only after dark", isOn: $prefs.sunScheduleEnabled)
                    .settingsRow()
                if prefs.sunScheduleEnabled {
                    LabeledContent("Location") {
                        HStack {
                            Text(locationSummary).foregroundStyle(.secondary)
                            Button(locating ? "Locating…" : "Use My Location", action: locate).disabled(locating)
                        }
                    }
                    .labeledContentStyle(.centeredRow)
                    .settingsRow()
                    TextField("Latitude", text: $latText)
                        .multilineTextAlignment(.trailing)
                        .onSubmit(saveManual)
                        .settingsRow()
                    TextField("Longitude", text: $lonText)
                        .multilineTextAlignment(.trailing)
                        .onSubmit(saveManual)
                        .settingsRow()
                    if let locationError { Text(locationError).foregroundStyle(.red) }
                    Picker("Turn on", selection: $prefs.sunsetOffsetMinutes) {
                        offsetOptions(event: "sunset", current: prefs.sunsetOffsetMinutes)
                    }
                    .settingsRow()
                    Picker("Turn off", selection: $prefs.sunriseOffsetMinutes) {
                        offsetOptions(event: "sunrise", current: prefs.sunriseOffsetMinutes)
                    }
                    .settingsRow()
                    if let rise = automation.todaySunrise, let set = automation.todaySunset {
                        LabeledContent("Today", value: "Sunrise \(rise.formatted(date: .omitted, time: .shortened)) · Sunset \(set.formatted(date: .omitted, time: .shortened))")
                            .settingsRow()
                    }
                    LabeledContent("Next", value: automation.nextEventDescription)
                        .settingsRow()
                }
            } header: {
                Text("Daylight")
            } footer: {
                Text("Lights are off during the day and come back after sunset. Sun times are calculated on this Mac; your location is looked up only when you press “Use My Location”.")
            }

            Section {
                Toggle("Lights off when Mac sleeps", isOn: $prefs.lightsOffOnSleep)
                    .settingsRow()
                Toggle("Wake speakers with Mac", isOn: $prefs.wakeChimeEnabled)
                    .settingsRow()
                Toggle("Wait for login after wake", isOn: $prefs.waitForUnlock)
                    .settingsRow()
                if prefs.wakeChimeEnabled {
                    LabeledContent("Test") {
                        HStack {
                            Button(testing ? "Playing…" : "Play Tone") {
                                testing = true
                                Task {
                                    await automation.playChime()
                                    testing = false
                                }
                            }
                            .disabled(testing)
                            Button("Run Wake") { automation.runWakeSequence(reason: "manual test", delay: 0) }
                        }
                    }
                    .labeledContentStyle(.centeredRow)
                    .settingsRow()
                    if !automation.lastWakeNote.isEmpty {
                        LabeledContent("Last wake", value: automation.lastWakeNote)
                            .settingsRow()
                    }
                }
            } header: {
                Text("Sleep & wake")
            } footer: {
                Text("If the speakers are in standby when the Mac starts or wakes, a short tone through the 3.5 mm output wakes them. With “Wait for login”, nothing happens at the lock screen: lights and tone follow once you've entered your password.")
            }

            if prefs.wakeChimeEnabled {
                Section {
                    Picker("Output", selection: $prefs.chimeDeviceUID) {
                        Text("Headphone jack (automatic)").tag("")
                        ForEach(devices) { Text($0.name).tag($0.uid) }
                    }
                    .settingsRow()
                    LabeledContent("Tone \(Int(prefs.chimeFrequency)) Hz") {
                        Slider(value: $prefs.chimeFrequency, in: 20...440, step: 5)
                    }
                    .settingsRow()
                    LabeledContent("Level \(Int(prefs.chimeLevelDB)) dB") {
                        Slider(value: $prefs.chimeLevelDB, in: -48...0, step: 1)
                    }
                    .settingsRow()
                    LabeledContent(String(format: "Length %.1f s", prefs.chimeDuration)) {
                        Slider(value: $prefs.chimeDuration, in: 0.5...5, step: 0.5)
                    }
                    .settingsRow()
                } header: {
                    Text("Wake tone")
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            devices = ChimePlayer.outputDevices()
            latText = prefs.latitude.map { String($0) } ?? ""
            lonText = prefs.longitude.map { String($0) } ?? ""
        }
    }

    private var locationSummary: String {
        guard let lat = prefs.latitude, let lon = prefs.longitude else { return "Not set" }
        return String(format: "%.2f, %.2f", lat, lon)
    }

    /// At the event, or 15–60 minutes before/after it; keeps an older custom value selectable.
    @ViewBuilder
    private func offsetOptions(event: String, current: Int) -> some View {
        let values = Set(stride(from: -60, through: 60, by: 15)).union([current]).sorted()
        ForEach(values, id: \.self) { minutes in
            Text(minutes == 0 ? "At \(event)" : "\(abs(minutes)) min \(minutes < 0 ? "before" : "after") \(event)").tag(minutes)
        }
    }

    private func saveManual() {
        guard let lat = Double(latText.replacingOccurrences(of: ",", with: ".")), (-90...90).contains(lat),
              let lon = Double(lonText.replacingOccurrences(of: ",", with: ".")), (-180...180).contains(lon) else {
            locationError = "Enter latitude (−90…90) and longitude (−180…180)."
            return
        }
        locationError = nil
        prefs.latitude = lat
        prefs.longitude = lon
    }

    private func locate() {
        locating = true
        locationError = nil
        AppController.shared.location.requestOnce { result in
            locating = false
            switch result {
            case .success(let c):
                prefs.latitude = c.latitude
                prefs.longitude = c.longitude
                latText = String(c.latitude)
                lonText = String(c.longitude)
            case .failure(let error):
                locationError = error.localizedDescription
            }
        }
    }
}

// MARK: - General

private struct GeneralSettings: View {
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–"
    }

    var body: some View {
        Form {
            Section {
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, on in
                        do {
                            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                            loginError = nil
                        } catch {
                            loginError = error.localizedDescription
                            launchAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    }
                    .settingsRow()
                if let loginError { Text(loginError).foregroundStyle(.red) }
                LabeledContent("Log file") {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Log.fileURL]) }
                }
                .labeledContentStyle(.centeredRow)
                .settingsRow()
            }
            Section {
                LabeledContent("Version", value: version)
                    .settingsRow()
                LabeledContent("Protocol research") {
                    Link("neqq3/soundsticks5-protocol", destination: URL(string: "https://github.com/neqq3/soundsticks5-protocol")!)
                }
                .settingsRow()
            } header: {
                Text("About")
            } footer: {
                Text("Unofficial controller for Harman Kardon SoundSticks 5 (Bluetooth edition). Not affiliated with HARMAN.")
            }
        }
        .formStyle(.grouped)
    }
}

/// Label and controls centred vertically. The default form row aligns them by text baseline,
/// which leaves extra space under rows that hold bordered buttons.
struct CenteredRowLabeledContentStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .center) {
            configuration.label
            Spacer()
            configuration.content
        }
    }
}

extension LabeledContentStyle where Self == CenteredRowLabeledContentStyle {
    static var centeredRow: CenteredRowLabeledContentStyle { .init() }
}

extension View {
    /// Same height for every settings row (that of a row holding a regular button), for an even rhythm.
    func settingsRow() -> some View { frame(minHeight: 24) }
}
