import SwiftUI

/// Press feedback for an entry the whole surface opens (Home's tiles and Ask box, invitation cards): the label
/// shrinks a little and dims to `pressed` without delaying the action; under Reduce Motion it only dims.
struct SenkoEntryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        SenkoEntryButtonBody(configuration: configuration)
    }
}

private struct SenkoEntryButtonBody: View {
    let configuration: ButtonStyleConfiguration
    #if targetEnvironment(macCatalyst)
    @Environment(\.senkoReduceMotion) private var reduceMotion
    @State private var hovered = false
    #endif

    var body: some View {
        configuration.label
            #if targetEnvironment(macCatalyst)
            .brightness(hovered && !configuration.isPressed ? -0.02 : 0)
            .onHover { hovered = $0 }
            .hoverEffect(.highlight)
            .animation(SenkoMotion.animation(.quick, reduceMotion: reduceMotion), value: hovered)
            #endif
            .senkoPress(configuration.isPressed)
    }
}
