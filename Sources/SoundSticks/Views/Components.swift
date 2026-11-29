import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

extension LightTheme {
    var gradient: LinearGradient {
        LinearGradient(colors: sliderHex.map(Color.init(hex:)), startPoint: .leading, endPoint: .trailing)
    }

    var tileGradient: AnyShapeStyle {
        switch self {
        case .sunrise:
            AnyShapeStyle(LinearGradient(colors: [0x7BAAC9, 0xCCDCE5, 0xF5DD9B, 0xEFA76E].map(Color.init(hex:)),
                                         startPoint: .top, endPoint: .bottom))
        case .fireplace:
            AnyShapeStyle(RadialGradient(colors: [0xFFC453, 0xE96B20, 0x9D301F, 0x49292B].map(Color.init(hex:)),
                                         center: UnitPoint(x: 0.5, y: 0.85), startRadius: 2, endRadius: 60))
        default:
            AnyShapeStyle(LinearGradient(colors: sliderHex.map(Color.init(hex:)),
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
        }
    }
}

/// 0…100 slider drawn over a gradient track. Reports every change while dragging.
struct GradientSlider<Track: ShapeStyle>: View {
    let value: Int
    let track: Track
    var enabled = true
    let onChange: (Int) -> Void

    @State private var dragValue: Double?

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let knob: CGFloat = 18
            let shown = dragValue ?? Double(value)
            let x = (width - knob) * shown / 100
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                    .frame(height: 10)
                    .overlay(Capsule().strokeBorder(.black.opacity(0.12)))
                Circle()
                    .fill(.white)
                    .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                    .frame(width: knob, height: knob)
                    .offset(x: x)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        let v = min(100, max(0, (g.location.x - knob / 2) / (width - knob) * 100))
                        if Int(v.rounded()) != Int((dragValue ?? -1).rounded()) { onChange(Int(v.rounded())) }
                        dragValue = v
                    }
                    .onEnded { _ in
                        if let v = dragValue { onChange(Int(v.rounded())) }
                        dragValue = nil
                    }
            )
        }
        .frame(height: 22)
        .opacity(enabled ? 1 : 0.4)
        .allowsHitTesting(enabled)
    }
}

/// Vertical EQ fader, -12…+12 app steps (±6 dB).
struct EQFader: View {
    let step: Int
    let index: Int
    let onChange: (Int) -> Void

    @State private var dragStep: Int?

    var body: some View {
        let shown = dragStep ?? step
        VStack(spacing: 4) {
            Text(formatted(shown))
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(shown == 0 ? .secondary : .primary)
            GeometryReader { geo in
                let h = geo.size.height
                let knob: CGFloat = 14
                let y = (h - knob) * (1 - CGFloat(shown + 12) / 24)
                ZStack(alignment: .top) {
                    Capsule().fill(.quaternary).frame(width: 4)
                    Rectangle().fill(.tertiary).frame(width: 10, height: 1).offset(y: h / 2)
                    Circle()
                        .fill(.white)
                        .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                        .frame(width: knob, height: knob)
                        .offset(y: y)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { g in
                            let ratio = 1 - min(1, max(0, (g.location.y - knob / 2) / (h - knob)))
                            let s = Int((ratio * 24).rounded()) - 12
                            if s != dragStep { onChange(s) }
                            dragStep = s
                        }
                        .onEnded { _ in dragStep = nil }
                )
                .onTapGesture(count: 2) { onChange(0) }
            }
            .frame(height: 96)
            Text(EQ.labels[index]).font(.system(size: 10)).foregroundStyle(.secondary)
        }
    }

    private func formatted(_ s: Int) -> String {
        let db = Double(EQ.gain(index: index, step: s))
        return db == 0 ? "0" : String(format: "%+.1f", db)
    }
}

struct SectionCard<Content: View>: View {
    let title: String
    var trailing: AnyView? = nil
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                trailing
            }
            content
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(.background.opacity(0.6)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.separator.opacity(0.5)))
    }
}

/// Reports when the hosting window (the menu-bar panel) becomes or stops being key,
/// i.e. when the panel is shown or closed. SwiftUI's onAppear/onDisappear don't fire reliably there.
struct WindowKeyObserver: NSViewRepresentable {
    let onChange: (Bool) -> Void

    func makeNSView(context: Context) -> ObservingView {
        let view = ObservingView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ view: ObservingView, context: Context) { view.onChange = onChange }

    final class ObservingView: NSView {
        var onChange: ((Bool) -> Void)?
        private var tokens: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            tokens.forEach(NotificationCenter.default.removeObserver)
            tokens.removeAll()
            guard let window else { return }
            let center = NotificationCenter.default
            tokens.append(center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self] _ in
                self?.onChange?(true)
            })
            tokens.append(center.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
                self?.onChange?(false)
            })
            if window.isKeyWindow { onChange?(true) }
        }
    }
}
