import SwiftUI

/// Press feedback for an entry the whole surface opens (Home's tiles and Ask box, invitation cards): the label
/// shrinks a little and dims to `pressed` without delaying the action; under Reduce Motion it only dims. Moved
/// unchanged from Home.
struct SenkoEntryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        SenkoEntryButtonBody(configuration: configuration)
    }
}

private struct SenkoEntryButtonBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if targetEnvironment(macCatalyst)
    @State private var hovered = false
    #endif

    var body: some View {
        configuration.label
            #if targetEnvironment(macCatalyst)
            .brightness(hovered && !configuration.isPressed ? -0.02 : 0)
            .scaleEffect(reduceMotion ? 1 : configuration.isPressed ? SenkoMotion.pressScale : 1)
            .onHover { hovered = $0 }
            .hoverEffect(.highlight)
            .animation(SenkoMotion.animation(.quick, reduceMotion: reduceMotion), value: hovered)
            #else
            .scaleEffect(reduceMotion ? 1 : configuration.isPressed ? SenkoMotion.pressScale : 1)
            #endif
            .opacity(configuration.isPressed ? SenkoOpacity.pressed : 1)
            .animation(SenkoMotion.animation(.quick, reduceMotion: reduceMotion), value: configuration.isPressed)
    }
}
