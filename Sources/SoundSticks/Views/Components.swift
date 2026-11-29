import AppKit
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
            // Knob matches the system slider at regular size on macOS 26: a 20×16 pt capsule.
            let knob: CGFloat = 20
            let shown = dragValue ?? Double(value)
            let x = (width - knob) * shown / 100
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                    .frame(height: 8)
                    .overlay(Capsule().strokeBorder(.black.opacity(0.12)))
                Capsule()
                    .fill(.white)
                    .overlay(Capsule().strokeBorder(.black.opacity(0.08), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.25), radius: 1.5, y: 0.5)
                    .frame(width: knob, height: 16)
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

/// Vertical EQ fader, -12…+12 app steps (±6 dB): a system NSSlider with a 0 dB tick mark.
struct EQFader: View {
    let step: Int
    let index: Int
    let onChange: (Int) -> Void

    var body: some View {
        VStack(spacing: 4) {
            Text(formatted(step))
                .font(.caption.monospacedDigit())
                .foregroundStyle(step == 0 ? .secondary : .primary)
            VerticalSlider(value: step, range: -12...12, onChange: onChange)
                .frame(height: 96)
            Text(EQ.labels[index]).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func formatted(_ s: Int) -> String {
        let db = Double(EQ.gain(index: index, step: s))
        return db == 0 ? "0" : String(format: "%+.1f", db)
    }
}

/// System vertical NSSlider with integer steps.
struct VerticalSlider: NSViewRepresentable {
    let value: Int
    let range: ClosedRange<Int>
    let onChange: (Int) -> Void

    func makeNSView(context: Context) -> NSSlider {
        let slider = NSSlider(value: Double(value), minValue: Double(range.lowerBound), maxValue: Double(range.upperBound),
                              target: context.coordinator, action: #selector(Coordinator.changed(_:)))
        slider.isVertical = true
        slider.isContinuous = true
        slider.numberOfTickMarks = 3  // bottom, 0 dB, top
        return slider
    }

    func updateNSView(_ slider: NSSlider, context: Context) {
        context.coordinator.onChange = onChange
        if Int(slider.doubleValue.rounded()) != value { slider.doubleValue = Double(value) }
    }

    func makeCoordinator() -> Coordinator { Coordinator(onChange: onChange) }

    final class Coordinator: NSObject {
        var onChange: (Int) -> Void
        private var last: Int?
        init(onChange: @escaping (Int) -> Void) { self.onChange = onChange }

        @objc func changed(_ slider: NSSlider) {
            let v = Int(slider.doubleValue.rounded())
            if v != last { last = v; onChange(v) }
            if NSApp.currentEvent?.type == .leftMouseUp { last = nil }
        }
    }
}

/// System NSSegmentedControl with segments filling the full width.
struct SegmentedControl: NSViewRepresentable {
    let labels: [String]
    let selected: Int
    let onSelect: (Int) -> Void

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl(labels: labels, trackingMode: .selectOne,
                                         target: context.coordinator, action: #selector(Coordinator.changed(_:)))
        control.segmentDistribution = .fillEqually
        control.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.onSelect = onSelect
        if control.selectedSegment != selected { control.selectedSegment = selected }
    }

    func makeCoordinator() -> Coordinator { Coordinator(onSelect: onSelect) }

    final class Coordinator: NSObject {
        var onSelect: (Int) -> Void
        init(onSelect: @escaping (Int) -> Void) { self.onSelect = onSelect }
        @objc func changed(_ control: NSSegmentedControl) { onSelect(control.selectedSegment) }
    }
}
