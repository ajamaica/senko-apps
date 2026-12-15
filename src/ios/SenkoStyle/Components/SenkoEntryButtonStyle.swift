import SwiftUI

/// Press feedback for an entry the whole surface opens (Home's tiles and Ask box, invitation cards): the label
/// shrinks a little and dims to `pressed` without delaying the action; under Reduce Motion it only dims. Moved
/// unchanged from Home.
struct SenkoEntryButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(reduceMotion ? 1 : configuration.isPressed ? 0.975 : 1)
            .opacity(configuration.isPressed ? SenkoOpacity.pressed : 1)
            .animation(SenkoMotion.animation(.quick, reduceMotion: reduceMotion), value: configuration.isPressed)
    }
}
