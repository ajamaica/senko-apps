import SwiftUI
import UIKit

/// Shared motion tokens (approved direction: purposeful, eased out, no bounce). Reduced motion shows the
/// finished state without movement: reach for `withSenkoAnimation`, `.senkoAnimation(_:value:)` or
/// `SenkoMotion.animation(_:reduceMotion:)`, which all apply that rule, before `SenkoMotion.ease`.
enum SenkoMotion {
    /// The four durations every animation picks from.
    enum Token: CaseIterable {
        /// Taps, toggles and other instant feedback.
        case quick
        /// Small state changes: selection, show/hide.
        case standard
        /// Layout changes: expanding, sliding between places.
        case emphasized
        /// Entrances.
        case entrance

        var duration: TimeInterval {
            switch self {
            case .quick: SenkoMotion.quick
            case .standard: SenkoMotion.standard
            case .emphasized: SenkoMotion.emphasized
            case .entrance: SenkoMotion.entrance
            }
        }

        /// The token for leaving: one shorter than arriving.
        var exit: Token {
            switch self {
            case .entrance: .emphasized
            case .emphasized: .standard
            case .standard, .quick: .quick
            }
        }
    }

    /// Taps, toggles and other instant feedback.
    static let quick: Double = 0.12
    /// Small state changes: selection, show/hide.
    static let standard: Double = 0.22
    /// Layout changes: expanding, sliding between places.
    static let emphasized: Double = 0.32
    /// Entrances.
    static let entrance: Double = 0.48
    /// How long a short passing note stays up (seconds).
    static let toastShort: Double = 1.6
    /// How long a long passing note stays up (seconds).
    static let toastLong: Double = 4.0
    /// One cycle of a steady loop (seconds): a spinner's turn, one step of marching ants.
    static let loopCycle: Double = 0.9
    /// One way of a pulse that breathes while work goes on (seconds).
    static let loopPulse: Double = 0.8
    /// One pass of a sweep or of an illustrated example (seconds); the style guide caps illustrated passes at 5.2.
    static let loopPass: Double = 2.8

    /// Movement that repeats for as long as real work goes on.
    enum Loop: Equatable {
        /// Steady and one way, over `loopCycle`: a spinner's turn.
        case cycle
        /// There and back on the shared curve, `loopPulse` each way: a mark that breathes.
        case pulse
        /// Steady and one way, over `loopPass`: a sweep across a surface.
        case pass
        /// One of a row of dots that move one after another: `entrance` each way, starting `quick` after the dot
        /// before it.
        case wave(order: Int)
    }

    /// The loop's animation, or nil under Reduce Motion: the view then shows its resting state.
    static func loop(_ loop: Loop, reduceMotion: Bool) -> Animation? {
        guard !reduceMotion else { return nil }
        switch loop {
        case .cycle: return .linear(duration: loopCycle).repeatForever(autoreverses: false)
        case .pulse: return ease(loopPulse).repeatForever(autoreverses: true)
        case .pass: return .linear(duration: loopPass).repeatForever(autoreverses: false)
        case .wave(let order): return ease(entrance).repeatForever(autoreverses: true).delay(Double(max(order, 0)) * quick)
        }
    }

    /// The shared curve for Core Animation.
    static var easeTiming: CAMediaTimingFunction {
        CAMediaTimingFunction(controlPoints: Float(easeCurve.x1), Float(easeCurve.y1), Float(easeCurve.x2), Float(easeCurve.y2))
    }

    /// How far a pressed control shrinks; a little less on the Mac.
    #if targetEnvironment(macCatalyst)
    static let pressScale: CGFloat = 0.985
    #else
    static let pressScale: CGFloat = 0.975
    #endif
    /// The size an arriving glyph starts from.
    static let swapScale: CGFloat = 0.6
    /// How far an arriving element travels up to its place.
    static let rise: CGFloat = 8
    /// The gap between items of a staggered entrance (seconds); items after the `staggerMax`th arrive with it.
    static let staggerStep: Double = 0.045
    static let staggerMax: Int = 6
    /// The fraction of finger travel applied past a drag's end stop.
    static let dragResistance: CGFloat = 0.3

    /// The settle spring's response (seconds) and damping fraction: things that come to rest where a finger left
    /// them, such as a dragged panel snapping into place.
    static let settleResponse: Double = 0.35
    static let settleDamping: Double = 0.86
    /// The settle spring. Does not check Reduce Motion: pair it with `@Environment(\.accessibilityReduceMotion)`.
    static var settle: Animation { .spring(response: settleResponse, dampingFraction: settleDamping) }

    /// The shared curve's control points, cubic-bezier(0.25, 1, 0.5, 1).
    static let easeCurve: (x1: Double, y1: Double, x2: Double, y2: Double) = (0.25, 1, 0.5, 1)

    /// Ease-out quart: fast start, gentle settle.
    static func ease(_ duration: Double) -> Animation {
        .timingCurve(easeCurve.x1, easeCurve.y1, easeCurve.x2, easeCurve.y2, duration: duration)
    }

    /// The eased progress of a step that runs from `start` to `end` within an overall 0…1 progress.
    static func step(_ progress: CGFloat, _ start: CGFloat, _ end: CGFloat) -> CGFloat {
        let local = min(max((progress - start) / max(end - start, 0.0001), 0), 1)
        return 1 - pow(1 - local, 4)
    }

    /// The token's animation, or nil (the change lands at once) under Reduce Motion. Views pass
    /// `@Environment(\.accessibilityReduceMotion)`; other code takes the system setting.
    static func animation(_ token: Token, reduceMotion: Bool = UIAccessibility.isReduceMotionEnabled) -> Animation? {
        reduceMotion ? nil : .senko(token)
    }

    /// `UIView.animate` on the shared curve. Under Reduce Motion the change lands at once (after `delay`).
    /// `options` carries behaviour flags only; the curve is always the shared ease-out. Main thread only, like
    /// `UIView.animate`; not annotated so that the UIKit code that is not actor-annotated can call it.
    static func animate(_ token: Token, delay: TimeInterval = 0, options: UIView.AnimationOptions = [],
                        reduceMotion: Bool = UIAccessibility.isReduceMotionEnabled,
                        animations: @escaping () -> Void, completion: (() -> Void)? = nil) {
        nonisolated(unsafe) let animations = animations
        nonisolated(unsafe) let completion = completion
        MainActor.assumeIsolated {
            if reduceMotion {
                let land = {
                    UIView.performWithoutAnimation(animations)
                    completion?()
                }
                if delay > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: land) } else { land() }
                return
            }
            CATransaction.begin()
            CATransaction.setAnimationTimingFunction(easeTiming)
            UIView.animate(withDuration: token.duration, delay: delay, options: options.union(.curveEaseOut),
                           animations: animations) { _ in completion?() }
            CATransaction.commit()
        }
    }
}

extension Animation {
    /// The shared ease-out curve at the token's duration. Does not check Reduce Motion: prefer
    /// `SenkoMotion.animation(_:reduceMotion:)` unless the animated change is a plain fade.
    static func senko(_ token: SenkoMotion.Token) -> Animation { SenkoMotion.ease(token.duration) }
}

extension EnvironmentValues {
    /// Set by the debug Style gallery only, to preview its samples with or without Reduce Motion.
    @Entry var senkoReduceMotionPreview: Bool?

    /// The system's Reduce Motion setting, which a view cannot override, or the gallery's preview of it.
    var senkoReduceMotion: Bool { senkoReduceMotionPreview ?? accessibilityReduceMotion }
}

/// `withAnimation` on a shared token; under Reduce Motion the change lands at once.
@discardableResult
func withSenkoAnimation<Result>(_ token: SenkoMotion.Token = .standard,
                                reduceMotion: Bool = UIAccessibility.isReduceMotionEnabled,
                                _ body: () throws -> Result) rethrows -> Result {
    try withAnimation(SenkoMotion.animation(token, reduceMotion: reduceMotion), body)
}

extension View {
    /// `.animation(_:value:)` on a shared token; under Reduce Motion the change lands at once.
    func senkoAnimation<Value: Equatable>(_ token: SenkoMotion.Token, value: Value) -> some View {
        modifier(SenkoAnimationModifier(token: token, value: value))
    }
}

private struct SenkoAnimationModifier<Value: Equatable>: ViewModifier {
    @Environment(\.senkoReduceMotion) private var reduceMotion
    let token: SenkoMotion.Token
    let value: Value

    func body(content: Content) -> some View {
        content.animation(SenkoMotion.animation(token, reduceMotion: reduceMotion), value: value)
    }
}
