import SwiftUI

/// The settle pattern, for a drag that is let go: which stop the surface comes to rest at, how it resists
/// past its ends, and the spring that takes it there.
enum SenkoSettle {
    /// Seconds of release velocity carried forward to find where a flick would land.
    static let projectionTime: Double = 0.2

    /// The stop nearest to where the release is heading, the lower one on a tie. Without stops the surface
    /// stays where it is. `velocity` is in points per second; one that is not finite counts as still.
    static func target(position: CGFloat, velocity: CGFloat, stops: [CGFloat]) -> CGFloat {
        let projected = position + (velocity.isFinite ? velocity : 0) * projectionTime
        return stops.min { (abs($0 - projected), $0) < (abs($1 - projected), $1) } ?? position
    }

    /// Where the surface is drawn for a drag at `position`: past either end of `range` it follows the finger
    /// only in part.
    static func resisted(_ position: CGFloat, in range: ClosedRange<CGFloat>) -> CGFloat {
        let end = min(max(position, range.lowerBound), range.upperBound)
        return end + (position - end) * SenkoMotion.dragResistance
    }

    /// The drag position that is drawn at `drawn`: the reverse of `resisted`.
    static func unresisted(_ drawn: CGFloat, in range: ClosedRange<CGFloat>) -> CGFloat {
        let end = min(max(drawn, range.lowerBound), range.upperBound)
        return end + (drawn - end) / SenkoMotion.dragResistance
    }

    /// The speed the settle starts at, in points per second: the release `velocity`, but toward the target no
    /// faster than would cover the `distance` left in `projectionTime`. A harder flick would carry the surface
    /// past its stop. `distance` is the signed travel left to the target.
    static func startVelocity(_ velocity: CGFloat, distance: CGFloat) -> CGFloat {
        guard velocity.isFinite, distance.isFinite else { return 0 }
        let limit = abs(distance) / projectionTime
        // Toward the target is the sign of the distance left.
        return distance >= 0 ? min(velocity, limit) : max(velocity, -limit)
    }

    /// The settle spring, carrying on at the release velocity (see `startVelocity`). `distance` is the signed
    /// travel left to the target. Nil (the change lands at once) under Reduce Motion.
    static func animation(velocity: CGFloat, distance: CGFloat, reduceMotion: Bool) -> Animation? {
        guard !reduceMotion else { return nil }
        // The spring takes its starting velocity as a share of the travel per second.
        let relative = Double(startVelocity(velocity, distance: distance) / distance)
        return .interpolatingSpring(mass: 1,
                                    stiffness: pow(2 * .pi / SenkoMotion.settleResponse, 2),
                                    damping: 4 * .pi * SenkoMotion.settleDamping / SenkoMotion.settleResponse,
                                    initialVelocity: relative.isFinite ? relative : 0)
    }
}

/// Lets a drag take over a panel that is still settling: the panel stops where it is drawn and follows the finger from
/// there. Without it the settle runs on under the finger. Keep one in `@State` and draw the panel with `senkoPanel`.
@MainActor final class SenkoPanelCatch {
    /// Where the panel was last drawn.
    fileprivate(set) var drawn: CGFloat = 0
    /// What the drag adds to the finger's travel; nil while no finger holds the panel. 0 for a drag from rest.
    private var gap: CGFloat?
    fileprivate var isHeld: Bool { gap != nil }

    /// Call on every change of the drag, with the finger's `translation` from the start of the drag. `place` is given
    /// the panel's distance from `rest`. `range` is the one the panel resists past.
    func follow(_ translation: CGFloat, rest: CGFloat, in range: ClosedRange<CGFloat>, _ place: (CGFloat) -> Void) {
        if let gap { return place(gap + translation) }
        // A settle's last point takes as long as the rest of it: that panel counts as at rest, or a quick flick would
        // lose its first event.
        guard abs(drawn - rest) > 1 else {
            gap = 0
            return place(translation)
        }
        // The first event already carries the travel that made it a drag: the panel stays put for that one.
        let caught = SenkoSettle.unresisted(drawn, in: range) - rest
        gap = caught - translation
        withAnimation(Animation(SenkoStop())) { place(caught) }
    }

    /// The drag is over: what to add to the finger's travel for the release.
    @discardableResult func end() -> CGFloat {
        defer { gap = nil }
        return gap ?? 0
    }
}

/// Ends the animation already running on a value and lands the new value at once. A change with no animation would
/// leave the running one going.
private struct SenkoStop: CustomAnimation {
    func animate<V: VectorArithmetic>(value: V, time: TimeInterval, context: inout AnimationContext<V>) -> V? { nil }

    func shouldMerge<V: VectorArithmetic>(previous: Animation, value: V, time: TimeInterval,
                                          context: inout AnimationContext<V>) -> Bool { true }
}

extension View {
    /// For a SwiftUI drag, which reports no end when the system cancels it: forgets the drag and runs `settle`.
    /// `isDragging` comes from the gesture's `@GestureState`. Does nothing after an end that called `end()`.
    func senkoDragCancelled(isDragging: Bool, catching panel: SenkoPanelCatch, settle: @escaping () -> Void) -> some View {
        onChange(of: isDragging) { _, now in
            guard !now, panel.isHeld else { return }
            panel.end()
            settle()
        }
    }

    /// Draws a panel at `position` with `place`, frame by frame, so that a drag can catch it where it is drawn.
    func senkoPanel<Placed: View>(at position: CGFloat, catching panel: SenkoPanelCatch,
                                  @ViewBuilder place: @escaping (Self, CGFloat) -> Placed) -> some View {
        SenkoPlacedPanel(animatableData: position, panel: panel, content: self, place: place)
    }
}

private struct SenkoPlacedPanel<Content: View, Placed: View>: View, @MainActor Animatable {
    var animatableData: CGFloat
    let panel: SenkoPanelCatch
    let content: Content
    let place: (Content, CGFloat) -> Placed

    var body: some View {
        let _ = panel.drawn = animatableData
        place(content, animatableData)
    }
}
