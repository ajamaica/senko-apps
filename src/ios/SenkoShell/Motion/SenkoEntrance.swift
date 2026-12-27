import SwiftUI

extension SenkoMotion {
    /// How long the item at `order` of a staggered entrance waits (seconds); items after the `staggerMax`th
    /// arrive with it.
    static func staggerDelay(order: Int) -> Double {
        Double(min(max(order, 0), staggerMax - 1)) * staggerStep
    }
}

/// Whether a screen's staggered entrance has run. The screen holds it in `@State`, so rows that come back
/// into view do not arrive again.
@Observable
final class SenkoEntrance {
    private(set) var hasPlayed = false

    func markPlayed() {
        if !hasPlayed { hasPlayed = true }
    }
}

extension View {
    /// The staggered entrance pattern: the item fades in and rises into place after the delay of its `order`,
    /// the first time only. It keeps its full size while it waits. Under Reduce Motion it is simply there.
    func senkoEntrance(order: Int, in entrance: SenkoEntrance) -> some View {
        modifier(SenkoEntranceModifier(order: order, entrance: entrance))
    }
}

private struct SenkoEntranceModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let order: Int
    let entrance: SenkoEntrance
    @State private var hasArrived = false

    func body(content: Content) -> some View {
        let atRest = hasArrived || entrance.hasPlayed || reduceMotion
        content
            .opacity(atRest ? 1 : 0)
            .offset(y: atRest ? 0 : SenkoMotion.rise)
            .onAppear {
                if !entrance.hasPlayed {
                    withAnimation(SenkoMotion.animation(.entrance, reduceMotion: reduceMotion)?
                        .delay(SenkoMotion.staggerDelay(order: order))) {
                        hasArrived = true
                    }
                }
                // On the next turn, so the siblings appearing in this pass still arrive.
                DispatchQueue.main.async { entrance.markPlayed() }
            }
    }
}
