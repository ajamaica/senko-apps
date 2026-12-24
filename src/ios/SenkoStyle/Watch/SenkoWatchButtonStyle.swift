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
            .labelStyle(WrappingLabel())
            .multilineTextAlignment(.center)
            .senkoType(.body, emphasis: true)
            .padding(.vertical, SenkoSpace.s4)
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

/// A `Label` keeps its title on one line on the Watch; a button's title has to wrap at large text.
private struct WrappingLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: SenkoSpace.s6) {
            configuration.icon
            configuration.title.fixedSize(horizontal: false, vertical: true)
        }
    }
}

#Preview {
    VStack {
        Button { } label: { Label("Check delivery of your task", systemImage: "arrow.clockwise") }
            .buttonStyle(SenkoWatchButtonStyle(.primary))
        Button("Edit") {}.buttonStyle(SenkoWatchButtonStyle(.secondary))
        Button("Edit") {}.buttonStyle(SenkoWatchButtonStyle(.secondary)).disabled(true)
    }
}
#endif
