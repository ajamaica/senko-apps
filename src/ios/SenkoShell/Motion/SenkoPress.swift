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

/// The press pattern and no other drawing, for a button whose label draws all of its own face. At rest it looks as
/// `.plain` does, disabled included.
struct SenkoPressButtonStyle: ButtonStyle {
    var dims = true

    func makeBody(configuration: Configuration) -> some View {
        SenkoPressButtonBody(dims: dims, configuration: configuration)
    }
}

/// A view of its own, so the disabled state is read where the button sits.
private struct SenkoPressButtonBody: View {
    /// What `.plain` draws a disabled label at; a custom style gets no dimming of its own.
    private static let disabledOpacity = 0.5
    let dims: Bool
    let configuration: ButtonStyleConfiguration
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        configuration.label
            .opacity(enabled ? 1 : Self.disabledOpacity)
            .senkoPress(configuration.isPressed, dims: dims)
    }
}

#if DEBUG
/// Set by any view that draws the press pattern, for tests (a hosted test cannot press a button).
struct SenkoPressAppliedKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}
#endif

private struct SenkoPressModifier: ViewModifier {
    @Environment(\.senkoReduceMotion) private var reduceMotion
    let isPressed: Bool
    let dims: Bool

    func body(content: Content) -> some View {
        let values = SenkoMotion.press(isPressed: isPressed, dims: dims, reduceMotion: reduceMotion)
        content
            // Only these two effects: a tap often changes the control's label or size in the update that ends the press,
            // and that change keeps its own timing.
            .animation(SenkoMotion.animation(.quick, reduceMotion: reduceMotion)) {
                $0.scaleEffect(values.scale).opacity(values.opacity)
            }
            #if DEBUG
            .transformPreference(SenkoPressAppliedKey.self) { $0 = true }
            #endif
    }
}
