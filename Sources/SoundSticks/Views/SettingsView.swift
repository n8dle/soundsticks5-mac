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

    var body: some View {
        Form {
            Section {
                Picker("Auto-off", selection: Binding(
                    get: { AutoOff(rawValue: model.state.autoOffConfigured ?? 600) ?? .tenMinutes },
                    set: { model.setAutoOff($0) })) {
                    ForEach(AutoOff.allCases) { Text($0.name).tag($0) }
                }
                .disabled(model.state.autoOffConfigured == nil)
                if let remaining = model.state.autoOffRemaining, let configured = model.state.autoOffConfigured, configured > 0 {
                    LabeledContent("Standby in", value: remaining == 0 ? "in standby" : Duration.seconds(remaining).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated)))
                }
                Toggle("Feedback tone", isOn: Binding(get: { model.state.feedbackTone ?? false },
                                                      set: { model.setFeedbackTone($0) }))
                    .disabled(model.state.feedbackTone == nil)
            } footer: {
                Text("Speakers go to standby after this much silence. With “Wake speakers” enabled in Automation, 10 minutes is a good choice.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Bluetooth name") {
                HStack {
                    TextField("New name", text: $newName)
                    Button("Rename") { model.rename(newName.trimmingCharacters(in: .whitespaces)) }
                        .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }

            Section {
                Button("Reload from speakers") { Task { await model.refresh() } }
                if let error = model.lastError {
                    Text(error).foregroundStyle(.red).font(.caption)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { if model.state.autoOffConfigured == nil { Task { await model.refresh() } } }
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
                Toggle("Lights on only after sunset", isOn: $prefs.sunScheduleEnabled)
                if prefs.sunScheduleEnabled {
                    HStack {
                        TextField("Latitude", text: $latText).frame(width: 90)
                        TextField("Longitude", text: $lonText).frame(width: 90)
                        Button("Save") { saveManual() }
                        Spacer()
                        Button(locating ? "Locating…" : "Use my location") { locate() }.disabled(locating)
                    }
                    if let locationError { Text(locationError).font(.caption).foregroundStyle(.red) }
                    Stepper("Turn on \(offsetText(prefs.sunsetOffsetMinutes)) sunset",
                            value: $prefs.sunsetOffsetMinutes, in: -180...180, step: 15)
                    Stepper("Turn off \(offsetText(prefs.sunriseOffsetMinutes)) sunrise",
                            value: $prefs.sunriseOffsetMinutes, in: -180...180, step: 15)
                    if let rise = automation.todaySunrise, let set = automation.todaySunset {
                        LabeledContent("Today", value: "sunrise \(rise.formatted(date: .omitted, time: .shortened)), sunset \(set.formatted(date: .omitted, time: .shortened))")
                    }
                    LabeledContent("Next", value: automation.nextEventDescription)
                }
            } header: {
                Text("Daylight")
            } footer: {
                Text("During the day the lights are switched off; after sunset they come back with the theme you chose. Sun times are calculated locally — location is looked up only when you press the button.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Toggle("Turn lights off when Mac sleeps", isOn: $prefs.lightsOffOnSleep)
                Toggle("Wake speakers when Mac starts or wakes", isOn: $prefs.wakeChimeEnabled)
                if prefs.wakeChimeEnabled {
                    Picker("Output", selection: $prefs.chimeDeviceUID) {
                        Text("Automatic (headphone jack)").tag("")
                        ForEach(devices) { Text($0.name).tag($0.uid) }
                    }
                    LabeledContent("Tone \(Int(prefs.chimeFrequency)) Hz") {
                        Slider(value: $prefs.chimeFrequency, in: 20...440, step: 5)
                    }
                    LabeledContent("Level \(Int(prefs.chimeLevelDB)) dB") {
                        Slider(value: $prefs.chimeLevelDB, in: -48...0, step: 1)
                    }
                    LabeledContent(String(format: "Length %.1f s", prefs.chimeDuration)) {
                        Slider(value: $prefs.chimeDuration, in: 0.5...5, step: 0.5)
                    }
                    HStack {
                        Button(testing ? "Playing…" : "Play test tone") {
                            testing = true
                            Task {
                                await automation.playChime()
                                testing = false
                            }
                        }
                        .disabled(testing)
                        Button("Run wake sequence") { automation.runWakeSequence(reason: "manual test", delay: 0) }
                    }
                    if !automation.lastWakeNote.isEmpty {
                        Text(automation.lastWakeNote).font(.caption).foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Sleep & wake")
            } footer: {
                Text("On wake the app asks the speakers over Bluetooth whether they are in standby and only then plays a short tone into the 3.5 mm output — the AUX input wakes them up.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            devices = ChimePlayer.outputDevices()
            latText = prefs.latitude.map { String($0) } ?? ""
            lonText = prefs.longitude.map { String($0) } ?? ""
        }
    }

    private func offsetText(_ minutes: Int) -> String {
        minutes == 0 ? "at" : minutes < 0 ? "\(-minutes) min before" : "\(minutes) min after"
    }

    private func saveManual() {
        guard let lat = Double(latText.replacingOccurrences(of: ",", with: ".")), (-90...90).contains(lat),
              let lon = Double(lonText.replacingOccurrences(of: ",", with: ".")), (-180...180).contains(lon) else {
            locationError = "Enter latitude (−90…90) and longitude (−180…180)"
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
                if let loginError { Text(loginError).font(.caption).foregroundStyle(.red) }
            }
            Section("Troubleshooting") {
                Button("Show log file") { NSWorkspace.shared.activateFileViewerSelecting([Log.fileURL]) }
            }
            Section("About") {
                Text("Unofficial controller for Harman Kardon SoundSticks 5 (Bluetooth edition). Not affiliated with HARMAN.")
                Text("Protocol research: github.com/neqq3/soundsticks5-protocol (Apache-2.0).")
                    .foregroundStyle(.secondary)
            }
            .font(.caption)
        }
        .formStyle(.grouped)
    }
}
