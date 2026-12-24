#if os(watchOS)
import SwiftUI

/// A full-width row that is a button: surface at rest, raised while pressed.
struct SenkoWatchRowStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth: .infinity, minHeight: SenkoControl.settingsRowHeight, alignment: .leading)
            .padding(.horizontal, SenkoSpace.s12)
            .padding(.vertical, SenkoSpace.s8)
            .background(configuration.isPressed ? SenkoColor.raised : SenkoColor.surface,
                        in: RoundedRectangle(cornerRadius: SenkoRadius.lg))
            .opacity(isEnabled ? 1 : SenkoOpacity.disabled)
            .contentShape(RoundedRectangle(cornerRadius: SenkoRadius.lg))
    }
}

#Preview {
    Button {} label: { SenkoWatchTaskLabel(title: "My schedule", icon: "calendar") }
        .buttonStyle(SenkoWatchRowStyle())
}
#endif
