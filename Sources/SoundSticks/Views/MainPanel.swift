import SwiftUI

/// Control panel shown inside the status-bar menu. Layout follows the system menu-bar menus
/// (Sound, Wi-Fi): bold title, secondary section headers, separators, no nested cards.
struct MainPanel: View {
    @Environment(SpeakerModel.self) private var model
    @Environment(Automation.self) private var automation
    @Environment(\.openSettings) private var openSettings

    private var loaded: Bool { model.state.lightOn != nil }
    private let inset: CGFloat = 14

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            volume
            lights
                .padding(.top, 16)
            equalizer
                .padding(.top, 16)
        }
        .padding(.top, 6)
        .padding(.bottom, 12)  // space before the Settings… item (no separator)
        .frame(width: 300)
        // Controls use the system secondary label colour instead of the accent blue.
        .tint(Color(nsColor: .secondaryLabelColor))
        // The "Settings…" menu item is AppKit; it needs SwiftUI's action to open the Settings scene.
        .onAppear { AppController.shared.openSettingsAction = openSettings }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.body.weight(.semibold))
    }

    // MARK: Header + volume (like the system Sound menu)

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("SoundSticks 5").font(.headline)
            Spacer()
            if model.isRefreshing || model.isBusy {
                ProgressView().controlSize(.mini)
            }
            Circle().fill(statusColor).frame(width: 6, height: 6)
            Text(statusText)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, inset)
        .padding(.bottom, 8)
        .help(model.lastError ?? "")
    }

    private var volume: some View {
        HStack(spacing: 8) {
            Image(systemName: "speaker.fill").foregroundStyle(.secondary)
            Slider(value: Binding(get: { Double(model.state.volume ?? 0) },
                                  set: { model.setVolume(Int($0.rounded())) }), in: 0...100)
            Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
        }
        .font(.system(size: 14))
        .padding(.horizontal, inset)
        .disabled(model.state.volume == nil)
    }

    private var statusText: String {
        if model.lastError != nil { return "Error" }
        switch model.status {
        case .idle: return loaded ? "Ready" : "Not connected"
        case .searching: return "Searching…"
        case .connecting: return "Connecting…"
        case .connected: return "Connected"
        case .unavailable: return "Unavailable"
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
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    sectionHeader("Lights")
                    if !automation.nextEventDescription.isEmpty, automation.nextEventDescription != "Off" {
                        Text(automation.nextEventDescription)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Toggle("", isOn: Binding(get: { state.lightOn ?? false }, set: { model.setLightOn($0) }))
                    .toggleStyle(.switch).labelsHidden()
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
                ForEach(LightTheme.allCases) { t in
                    themeTile(t, selected: state.theme == t)
                }
            }
            .padding(.horizontal, -3)  // tiles carry a 3 pt ring margin; keep their edges on the panel inset

            sliderRow("Color", value: state.currentColor) {
                Button("Reset") { model.resetColor() }
                    .buttonStyle(.borderless)
            }
            GradientSlider(value: state.currentColor ?? theme.defaultColor, track: theme.gradient, enabled: loaded) {
                model.setColor($0)
            }

            sliderRow("Brightness", value: state.brightness) { EmptyView() }
            GradientSlider(value: state.brightness ?? 50,
                           track: LinearGradient(colors: [Color(hex: 0xA9ACB1), Color(hex: 0xC8CACC), Color(hex: 0xFAF7F4)],
                                                 startPoint: .leading, endPoint: .trailing),
                           enabled: loaded) {
                model.setBrightness($0)
            }

            // System segmented control; SwiftUI's Picker can't stretch its segments to the full width.
            SegmentedControl(labels: LightSpeed.allCases.map(\.name),
                             selected: LightSpeed.allCases.firstIndex(of: state.speed ?? .medium) ?? 1) {
                model.setSpeed(LightSpeed.allCases[$0])
            }
            .controlSize(.large)  // capsule shape on macOS 26
            .disabled(state.theme == .staticLight)  // Solid doesn't animate, so speed has no effect
        }
        .padding(.horizontal, inset)
        .disabled(!loaded)
    }

    /// Gradient tile with a fixed dark label (readable over every theme's light centre).
    /// The selected tile gets an outer ring with a small gap, in the system label colour.
    private func themeTile(_ t: LightTheme, selected: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)  // squircle
        return Button { model.selectTheme(t) } label: {
            t.tileBackground(color: model.state.colors[t])
                .clipShape(shape)
                .overlay(shape.strokeBorder(.black.opacity(0.12)))  // same faint edge as the slider tracks
                .frame(height: 36)
                .overlay(
                    Text(t.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.black.opacity(0.8))
                )
                .padding(3)
                .overlay(
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .strokeBorder(selected ? Color.primary : .clear, lineWidth: 2)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(t.name) theme")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func sliderRow<Accessory: View>(_ title: String, value: Int?, @ViewBuilder accessory: () -> Accessory) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.callout)
            Spacer()
            accessory().font(.subheadline)
            Text(value.map(String.init) ?? "–")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .frame(height: 18)
        .padding(.bottom, -5)  // same title-to-slider gap as the Ambilight panel
    }

    // MARK: EQ

    private var equalizer: some View {
        let steps = model.state.eqSteps ?? Array(repeating: 0, count: 7)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                sectionHeader("Equalizer")
                Spacer()
                Button("Reset") { model.setEQ(Array(repeating: 0, count: 7)) }
                    .buttonStyle(.borderless)
                    .font(.subheadline)
            }
            HStack(spacing: 0) {
                ForEach(0..<7, id: \.self) { i in
                    EQFader(step: steps[i], index: i) { model.setEQ(band: i, step: $0) }
                }
            }
        }
        .padding(.horizontal, inset)
        .disabled(model.state.eqSteps == nil)
    }
}
