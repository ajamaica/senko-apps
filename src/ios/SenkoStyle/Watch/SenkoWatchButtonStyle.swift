#if os(watchOS)
import SwiftUI

/// The Watch's two text buttons. `primary` is the one filled action on a screen; `secondary` is a quiet action
/// beside it. Both are full-width capsules whose label wraps at large text.
struct SenkoWatchButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary }

    private let kind: Kind
    @Environment(\.isEnabled) private var isEnabled

    init(_ kind: Kind) { self.kind = kind }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .senkoType(.body, emphasis: true)
            .foregroundStyle(kind == .primary ? SenkoColor.onEmber : SenkoColor.ink)
            .frame(maxWidth: .infinity,
                   minHeight: kind == .primary ? SenkoControl.Action.height : SenkoControl.Action.compactHeight)
            .padding(.horizontal, SenkoSpace.s12)
            .background(fill(pressed: configuration.isPressed), in: Capsule())
            .opacity(isEnabled ? 1 : SenkoOpacity.disabled)
            .contentShape(Capsule())
    }

    private func fill(pressed: Bool) -> Color {
        switch kind {
        case .primary: SenkoColor.ember.opacity(pressed ? SenkoOpacity.pressed : 1)
        case .secondary: pressed ? SenkoColor.raised : SenkoColor.surface
        }
    }
}

#Preview {
    VStack {
        Button("Ask Senko") {}.buttonStyle(SenkoWatchButtonStyle(.primary))
        Button("Edit") {}.buttonStyle(SenkoWatchButtonStyle(.secondary))
        Button("Edit") {}.buttonStyle(SenkoWatchButtonStyle(.secondary)).disabled(true)
    }
}
#endif
