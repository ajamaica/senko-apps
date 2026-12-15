import CoreGraphics

/// When a drag that pulls a surface away dismisses it: far enough, or flicked. One set of numbers for
/// every such surface. (The History drawer keeps its own rule, sized to its travel.)
enum DismissGesture {
    enum Surface {
        /// A full-screen viewer: the image viewer, the video player.
        case fullScreen
        /// A short strip such as a banner, which has less room to travel.
        case small
    }

    /// Seconds of release velocity carried forward to find where a flick would land.
    static let projectionTime: CGFloat = 0.2

    /// Travel in the dismiss direction at which letting go dismisses.
    static func distance(for surface: Surface) -> CGFloat {
        switch surface {
        case .fullScreen: 80
        case .small: 40
        }
    }

    /// Where a flick must be heading to dismiss before it has travelled `distance`.
    static func flickDistance(for surface: Surface) -> CGFloat { distance(for: surface) * 2 }

    /// The drag has gone far enough that letting go dismisses: the moment for the threshold haptic.
    static func isArmed(translation: CGFloat, surface: Surface = .fullScreen) -> Bool {
        translation >= distance(for: surface)
    }

    /// `translation` and `velocity` (points per second) are measured along the dismiss direction, positive
    /// away from the resting place. A drag that ends behind its start never dismisses, whatever its speed.
    static func shouldDismiss(translation: CGFloat, velocity: CGFloat = 0, surface: Surface = .fullScreen) -> Bool {
        guard translation > 0 else { return false }
        if isArmed(translation: translation, surface: surface) { return true }
        return translation + velocity * projectionTime >= flickDistance(for: surface)
    }
}
