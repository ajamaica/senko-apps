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

    /// The settle spring, carrying on at the release velocity. `distance` is the signed travel left to the
    /// target. Nil (the change lands at once) under Reduce Motion.
    static func animation(velocity: CGFloat, distance: CGFloat, reduceMotion: Bool) -> Animation? {
        guard !reduceMotion else { return nil }
        // The spring takes its starting velocity as a share of the travel per second.
        let relative = Double(velocity / distance)
        return .interpolatingSpring(mass: 1,
                                    stiffness: pow(2 * .pi / SenkoMotion.settleResponse, 2),
                                    damping: 4 * .pi * SenkoMotion.settleDamping / SenkoMotion.settleResponse,
                                    initialVelocity: relative.isFinite ? relative : 0)
    }
}
