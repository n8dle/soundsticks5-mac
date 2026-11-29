import SwiftUI

struct MainPanel: View {
    @Environment(SpeakerModel.self) private var model
    @Environment(Automation.self) private var automation
    @Environment(\.openWindow) private var openWindow

    private var loaded: Bool { model.state.lightOn != nil }

    var body: some View {
        VStack(spacing: 10) {
            header
            lights
            volume
            equalizer
            footer
        }
        .padding(12)
        .frame(width: 340)
        .background(WindowKeyObserver { isOpen in isOpen ? model.panelOpened() : model.panelClosed() })
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("SoundSticks 5").font(.title3.weight(.semibold))
                HStack(spacing: 5) {
                    Circle().fill(statusColor).frame(width: 7, height: 7)
                    Text(statusText).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Spacer()
            if model.isRefreshing || model.isBusy {
                ProgressView().controlSize(.small)
            }
            Button {
                Task { await model.refresh() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .help("Reload state from speakers")
        }
    }

    private var statusText: String {
        if let error = model.lastError { return error }
        switch model.status {
        case .idle: return loaded ? "Ready" : "Not connected"
        case .searching: return "Searching…"
        case .connecting: return "Connecting…"
        case .connected: return "Connected"
        case .unavailable(let reason): return reason
        }
    }

    private var statusColor: Color {
        if model.lastError != nil { return .red }
        switch model.status {
        case .connected: return .green
        case .searching, .connecting: return .orange
        case .unavailable: return .red
        case .idle: return loaded ? .green.opacity(0.6) : .gray
        }
    }

    // MARK: Lights

    private var lights: some View {
        let state = model.state
        let theme = state.theme ?? .ocean
        return SectionCard(title: "Lights", trailing: AnyView(
            Toggle("", isOn: Binding(get: { state.lightOn ?? false }, set: { model.setLightOn($0) }))
                .toggleStyle(.switch).labelsHidden().controlSize(.small)
        )) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(LightTheme.allCases) { t in
                    Button { model.selectTheme(t) } label: {
                        RoundedRectangle(cornerRadius: 10)
                            .fill(t.tileGradient)
                            .frame(height: 46)
                            .overlay(
                                Text(t.name)
                                    .font(.system(size: 11, weight: state.theme == t ? .bold : .medium))
                                    .foregroundStyle(state.theme == t ? .white : .black.opacity(0.65))
                                    .shadow(color: .black.opacity(state.theme == t ? 0.4 : 0), radius: 2)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10)
                                    .strokeBorder(state.theme == t ? Color.accentColor : .clear, lineWidth: 2.5)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            labeled("Color", value: state.currentColor.map(String.init)) {
                Button("Reset") { model.resetColor() }
                    .buttonStyle(.borderless).font(.caption)
            }
            GradientSlider(value: state.currentColor ?? theme.defaultColor, track: theme.gradient, enabled: loaded) {
                model.setColor($0)
            }

            labeled("Brightness", value: state.brightness.map(String.init))
            GradientSlider(value: state.brightness ?? 50,
                           track: LinearGradient(colors: [Color(hex: 0x93969D), Color(hex: 0xFAF7F3)],
                                                 startPoint: .leading, endPoint: .trailing),
                           enabled: loaded) {
                model.setBrightness($0)
            }

            Picker("Speed", selection: Binding(get: { state.speed ?? .medium }, set: { model.setSpeed($0) })) {
                ForEach(LightSpeed.allCases) { Text($0.name).tag($0) }
            }
            .pickerStyle(.segmented)
            .disabled(!loaded)

            if !automation.nextEventDescription.isEmpty, automation.nextEventDescription != "Off" {
                Label("Sun schedule: \(automation.nextEventDescription)", systemImage: "sun.horizon")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .disabled(!loaded)
    }

    // MARK: Volume

    private var volume: some View {
        SectionCard(title: "Volume", trailing: AnyView(
            Text(model.state.volume.map(String.init) ?? "–").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        )) {
            HStack {
                Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                Slider(value: Binding(get: { Double(model.state.volume ?? 0) },
                                      set: { model.setVolume(Int($0.rounded())) }), in: 0...100)
                Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
            }
        }
        .disabled(model.state.volume == nil)
    }

    // MARK: EQ

    private var equalizer: some View {
        let steps = model.state.eqSteps ?? Array(repeating: 0, count: 7)
        return SectionCard(title: "Equalizer", trailing: AnyView(
            Button("Reset") { model.setEQ(Array(repeating: 0, count: 7)) }
                .buttonStyle(.borderless).font(.caption)
        )) {
            HStack(spacing: 0) {
                ForEach(0..<7, id: \.self) { i in
                    EQFader(step: steps[i], index: i) { model.setEQ(band: i, step: $0) }
                }
            }
        }
        .disabled(model.state.eqSteps == nil)
    }

    // MARK: Footer

    private var footer: some View {
        HStack {
            Button("Settings…") {
                openWindow(id: "settings")
                NSApp.activate(ignoringOtherApps: true)
            }
            Spacer()
            Button("Quit") { NSApp.terminate(nil) }
        }
        .buttonStyle(.borderless)
        .font(.callout)
    }

    private func labeled(_ title: String, value: String?, @ViewBuilder accessory: () -> some View = { EmptyView() }) -> some View {
        HStack {
            Text(title).font(.subheadline)
            Spacer()
            accessory()
            Text(value ?? "–").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
    }
}
