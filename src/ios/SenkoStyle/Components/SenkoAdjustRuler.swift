import SwiftUI

/// Photos' Adjust dials: a value set by where the finger is along the control, previewed live while it moves. Android's
/// `SenkoAdjustRuler`. `ruler` (the phone): 1 × 16 ticks in `line` every 12, a 2 × 24 mark in `secondary` at `origin`,
/// a 4 ember fill from `origin` (or the range's start) to the value and a 4 × 34 ember bar for the knob, 48 tall.
/// `slim` (the wide row): a 4 track in `line` (Android's `outline`, the same colour), a 1 × 10 mark at `origin`, the ember
/// fill and a 14 `ink` knob ringed in `surface`, 48 tall like the ruler. The drawing metrics are `Metrics`, Android's
/// `SenkoAdjustRulerMetrics`. The knob's travel is inset 8 from each end. Only a horizontal drag moves it (`onDrag` on each
/// move, `onEnd` on lift or cancel); a vertical one is left to the panel's scroll. The arrow keys step through `onStep`.
/// VoiceOver and UI tests meet a system slider in its place: `label`, `valueText` spoken, one `nudge` per swipe, each
/// change final through `onSet`.
struct SenkoAdjustRuler: View {
    enum Form { case ruler, slim }

    let value: Double
    let range: ClosedRange<Double>
    /// The resting value the fill starts from and the mark sits at; nil: the range's start, no mark.
    let origin: Double?
    let form: Form
    let label: Text
    let valueText: String
    let nudge: Double
    let onSet: (Double) -> Void
    let onDrag: (Double) -> Void
    let onEnd: () -> Void
    let onStep: (AccessibilityAdjustmentDirection) -> Void

    @GestureState private var touching = false
    /// The drag's direction, decided on its first move: a vertical one scrolls the panel instead.
    @State private var horizontal: Bool?

    /// The drawing metrics, as Android's `SenkoAdjustRulerMetrics`.
    enum Metrics {
        static let tick: CGFloat = 16
        static let tickStep: CGFloat = 12
        static let hairline: CGFloat = 1
        static let centreMark: CGFloat = 24
        static let fill: CGFloat = 4
        static let knobBar: CGFloat = 34
        static let slimMark: CGFloat = 10
        static let slimKnob: CGFloat = 14
    }

    /// The knob's travel is inset this far from each end, so both ends stay reachable under a finger.
    static let inset: CGFloat = SenkoSpace.s8
    /// Both forms' height: the touch minimum.
    static let rulerHeight: CGFloat = SenkoControl.hitArea
    static let slimHeight: CGFloat = SenkoControl.hitArea

    static func value(at x: CGFloat, width: CGFloat, range: ClosedRange<Double>) -> Double {
        let travel = max(1, width - inset * 2)
        let fraction = min(1, max(0, (x - inset) / travel))
        return range.lowerBound + Double(fraction) * (range.upperBound - range.lowerBound)
    }

    static func position(_ value: Double, width: CGFloat, range: ClosedRange<Double>) -> CGFloat {
        let span = range.upperBound - range.lowerBound
        let fraction = span > 0 ? (value - range.lowerBound) / span : 0
        return inset + CGFloat(min(1, max(0, fraction))) * max(1, width - inset * 2)
    }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width, height = proxy.size.height
            let knob = Self.position(value, width: width, range: range)
            let start = Self.position(origin ?? range.lowerBound, width: width, range: range)
            ZStack(alignment: .topLeading) {
                switch form {
                case .ruler:
                    Canvas { context, size in
                        var ticks = Path()
                        var x = Self.inset
                        while x <= size.width - Self.inset + 0.5 {
                            ticks.addRect(CGRect(x: x, y: size.height / 2 - Metrics.tick / 2, width: Metrics.hairline, height: Metrics.tick))
                            x += Metrics.tickStep
                        }
                        context.fill(ticks, with: .color(SenkoColor.line))
                        if origin != nil {
                            context.fill(Path(CGRect(x: start - Metrics.fill / 4, y: size.height / 2 - Metrics.centreMark / 2,
                                                     width: Metrics.fill / 2, height: Metrics.centreMark)),
                                         with: .color(SenkoColor.secondary))
                        }
                    }
                    Capsule().fill(SenkoColor.ember)
                        .frame(width: abs(knob - start), height: Metrics.fill)
                        .offset(x: min(knob, start), y: height / 2 - Metrics.fill / 2)
                    Capsule().fill(SenkoColor.ember)
                        .frame(width: Metrics.fill, height: Metrics.knobBar)
                        .offset(x: knob - Metrics.fill / 2, y: height / 2 - Metrics.knobBar / 2)
                case .slim:
                    Capsule().fill(SenkoColor.line)
                        .frame(width: max(0, width - Self.inset * 2), height: Metrics.fill)
                        .offset(x: Self.inset, y: height / 2 - Metrics.fill / 2)
                    if origin != nil {
                        Rectangle().fill(SenkoColor.secondary).frame(width: Metrics.hairline, height: Metrics.slimMark)
                            .offset(x: start - Metrics.hairline / 2, y: height / 2 - Metrics.slimMark / 2)
                    }
                    Capsule().fill(SenkoColor.ember)
                        .frame(width: abs(knob - start), height: Metrics.fill)
                        .offset(x: min(knob, start), y: height / 2 - Metrics.fill / 2)
                    Circle().fill(SenkoColor.ink)
                        .overlay { Circle().strokeBorder(SenkoColor.surface, lineWidth: SenkoBorder.regular) }
                        .frame(width: Metrics.slimKnob, height: Metrics.slimKnob)
                        .offset(x: knob - Metrics.slimKnob / 2, y: height / 2 - Metrics.slimKnob / 2)
                }
            }
            .frame(width: width, height: height, alignment: .topLeading)
            .contentShape(Rectangle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 4)
                    .updating($touching) { _, state, _ in state = true }
                    .onChanged { drag in
                        if horizontal == nil {
                            horizontal = abs(drag.translation.width) >= abs(drag.translation.height)
                        }
                        guard horizontal == true else { return }
                        onDrag(Self.value(at: drag.location.x, width: width, range: range))
                    }
                    .onEnded { _ in
                        horizontal = nil
                        onEnd()
                    }
            )
        }
        .frame(height: form == .ruler ? Self.rulerHeight : Self.slimHeight)
        // A cancelled drag (the panel disabled, a fold) never calls onEnded: its end is the state resetting.
        .onChange(of: touching) { _, now in
            if !now { horizontal = nil; onEnd() }
        }
        .focusable()
        .onKeyPress(.rightArrow) { onStep(.increment); return .handled }
        .onKeyPress(.leftArrow) { onStep(.decrement); return .handled }
        .accessibilityRepresentation {
            Slider(value: Binding(get: { value }, set: { onSet($0) }), in: range, step: nudge) { label }
                .accessibilityValue(valueText)
        }
    }
}

/// A dial's value inside its 44 ring: `micro` emphasis with tabular figures, never above `micro`'s default size. The
/// fit rule: a long value (−100) shrinks to fit the ring, down to 60% (`minScale`); it never wraps or clips. This is
/// the one shrink-to-fit size in the style, and it lives only here. Android's `SenkoAdjustDialReadout`.
struct SenkoAdjustDialReadout: View {
    let text: String
    let color: Color
    static let minScale: CGFloat = SenkoFitScale.most.factor

    var body: some View {
        Text(verbatim: text)
            .senkoType(.micro, emphasis: true).monospacedDigit()
            .foregroundStyle(color)
            .lineLimit(1).minimumScaleFactor(Self.minScale).padding(.horizontal, SenkoSpace.s4)
            .dynamicTypeSize(...DynamicTypeSize.large)
    }
}
