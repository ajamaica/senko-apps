import SwiftUI

/// How a control looks while a finger is on it.
struct SenkoPressValues: Equatable {
    var scale: CGFloat
    var opacity: Double
}

extension SenkoMotion {
    /// A pressed control shrinks and, when `dims`, fades. Reduce Motion drops the shrink and keeps the fade.
    static func press(isPressed: Bool, dims: Bool, reduceMotion: Bool) -> SenkoPressValues {
        SenkoPressValues(scale: isPressed && !reduceMotion ? pressScale : 1,
                         opacity: isPressed && dims ? SenkoOpacity.pressed : 1)
    }
}

extension View {
    /// The press pattern, for a control that knows whether it is pressed (a `ButtonStyle`'s `isPressed`).
    func senkoPress(_ isPressed: Bool, dims: Bool = true) -> some View {
        modifier(SenkoPressModifier(isPressed: isPressed, dims: dims))
    }
}

private struct SenkoPressModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let isPressed: Bool
    let dims: Bool

    func body(content: Content) -> some View {
        let values = SenkoMotion.press(isPressed: isPressed, dims: dims, reduceMotion: reduceMotion)
        content
            .scaleEffect(values.scale)
            .opacity(values.opacity)
            .animation(SenkoMotion.animation(.quick, reduceMotion: reduceMotion), value: isPressed)
    }
}
