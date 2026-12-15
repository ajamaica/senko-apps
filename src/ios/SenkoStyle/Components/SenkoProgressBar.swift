import SwiftUI

/// A progress bar: 4 pt high, ember on `raised`. `value` is 0 to 1; with no value (`SenkoProgressBar()`) it is the
/// indeterminate bar (a download of unknown size): an ember segment slides from the leading edge to the trailing one,
/// and under Reduce Motion the whole bar pulses its opacity slowly instead, as the spinner does. The indeterminate bar
/// takes a shorter parent's height (a 2 pt strip); VoiceOver reads it as "In progress".
struct SenkoProgressBar: View {
    let value: Double?

    init(value: Double) { self.value = value }

    /// The indeterminate bar.
    init() { self.value = nil }

    var body: some View {
        if let value {
            let fraction = min(max(value, 0), 1)
            // The fill is a plain bar clipped to the track's capsule: a sliver (a value near 0) then keeps the track's
            // round end, where a capsule of its own, narrower than it is tall, drew a square-edged tick.
            Capsule().fill(SenkoColor.raised)
                .frame(height: SenkoControl.progressBarHeight)
                .overlay(alignment: .leading) {
                    GeometryReader { proxy in
                        Rectangle().fill(SenkoColor.ember).frame(width: proxy.size.width * fraction)
                    }
                }
                .clipShape(Capsule())
                .accessibilityElement()
                .accessibilityValue(Text(fraction, format: .percent.precision(.fractionLength(0))))
        } else {
            SenkoIndeterminateBar()
        }
    }
}

/// The bar with no measure. Driven by the clock, so it keeps moving when it is shown again.
private struct SenkoIndeterminateBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// One pass of the segment, and one fade down and back under Reduce Motion (the spinner's pulse).
    static let pass: TimeInterval = 1.4
    static let pulse: TimeInterval = 2.4
    static let pulseLowOpacity = 0.35
    /// The segment's share of the track.
    static let segment: CGFloat = 0.3

    var body: some View {
        TimelineView(.animation) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            GeometryReader { proxy in
                let width = proxy.size.width
                if reduceMotion {
                    let phase = time.truncatingRemainder(dividingBy: Self.pulse) / Self.pulse
                    Capsule().fill(SenkoColor.ember)
                        .opacity(1 - (1 - Self.pulseLowOpacity) * (1 - abs(1 - 2 * phase)))
                } else {
                    // From just before the leading edge to just past the trailing one (right to left in RTL).
                    let phase = CGFloat(time.truncatingRemainder(dividingBy: Self.pass) / Self.pass)
                    let segment = width * Self.segment
                    let start = -segment + (width + segment) * phase
                    Capsule().fill(SenkoColor.ember)
                        .frame(width: segment)
                        .readingOffset(x: start)
                        .frame(width: width, alignment: .leading)
                }
            }
            .background(Capsule().fill(SenkoColor.raised))
            .clipShape(Capsule())
        }
        // The token height, or less when the parent offers less (a 2 pt strip).
        .frame(minHeight: 0, maxHeight: SenkoControl.progressBarHeight)
        .accessibilityElement()
        .accessibilityLabel(Text("In progress"))
        .accessibilityAddTraits(.updatesFrequently)
    }
}
