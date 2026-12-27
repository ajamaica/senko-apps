import SwiftUI

/// A small spinner: a 270° arc on a 2 pt ring, 20 pt (16 small), ember unless `color` says otherwise (the action
/// button's loading state draws it in its label colour). VoiceOver reads it as "In progress". Under
/// Reduce Motion it does not turn; it pulses its opacity slowly so it does not read as a hang. Driven by the clock, so
/// it keeps moving when it is shown again. It is one element on a fixed square of its nominal size (20 or 16), the ring
/// and its stroke drawn inside it and clipped to it, so its frame never follows the turning arc and never grows a caller.
struct SenkoSpinner: View {
    enum Size { case regular, small }
    let size: Size
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ size: Size = .regular, color: Color = SenkoColor.ember) { self.size = size; self.color = color }

    private var diameter: CGFloat { size == .regular ? SenkoControl.Spinner.regular : SenkoControl.Spinner.small }

    /// One turn, and one fade down and back under Reduce Motion.
    // `motion.loop.cycle`, written out: this file is also built where `SenkoMotion` is not.
    private static let turn: TimeInterval = 0.9
    private static let pulse: TimeInterval = 2.4
    private static let pulseLowOpacity = 0.35

    /// The fixed square: the nominal size. The ring's stroke is inset so its outer edge meets the square.
    var side: CGFloat { diameter }

    var body: some View {
        Color.clear.frame(width: side, height: side)
            .overlay { ring }
            .clipped()
            .accessibilityElement()
            .accessibilityLabel(Text("In progress"))
            .accessibilityAddTraits(.updatesFrequently)
    }

    private var ring: some View {
        TimelineView(.animation) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            let angle = reduceMotion ? 0 : time.truncatingRemainder(dividingBy: Self.turn) / Self.turn * 360
            let phase = time.truncatingRemainder(dividingBy: Self.pulse) / Self.pulse
            let opacity = reduceMotion ? 1 - (1 - Self.pulseLowOpacity) * (1 - abs(1 - 2 * phase)) : 1
            Circle().trim(from: 0, to: 0.75)
                .stroke(color, style: StrokeStyle(lineWidth: SenkoControl.Spinner.stroke, lineCap: .round))
                .padding(SenkoControl.Spinner.stroke / 2)
                .frame(width: diameter, height: diameter)
                .rotationEffect(.degrees(angle))
                .opacity(opacity)
        }
        .frame(width: diameter, height: diameter)
        .accessibilityHidden(true)
    }
}
