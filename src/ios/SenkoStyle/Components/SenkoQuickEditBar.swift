import SwiftUI

/// A quick-edit sheet's ✕ and ✓: two circles in the bar (cancel leading, confirm trailing), or in iPhone Duo's
/// outer-display side rail when it shows (see `sideRailActions`), as `senkoSheetClose` does for a lone ✕.
private struct SenkoQuickEditBar: ViewModifier {
    let cancelLabel: LocalizedStringKey
    let confirmLabel: LocalizedStringKey
    let confirmDisabled: Bool
    let onCancel: () -> Void
    let onConfirm: () -> Void
    @State private var sideRail = WindowMetrics.hasSideRail()

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if !sideRail { cancel }
                }.sharedBackgroundVisibility(.hidden)
                ToolbarItem(placement: .confirmationAction) {
                    if !sideRail { confirm }
                }.sharedBackgroundVisibility(.hidden)
            }
            .sideRailActions(sideRail) { cancel; confirm }
            .tracksSideRail($sideRail)
    }

    private var cancel: some View {
        Button(action: onCancel) { SenkoCircleLabel(symbol: "xmark") }
            .buttonStyle(.senkoCircle).accessibilityLabel(cancelLabel)
    }

    private var confirm: some View {
        Button(action: onConfirm) { SenkoCircleLabel(symbol: "checkmark") }
            .buttonStyle(.senkoCircle).disabled(confirmDisabled).opacity(confirmDisabled ? SenkoOpacity.disabled : 1)
            .accessibilityLabel(confirmLabel)
            // The bar's confirmation placement marks its item selected; a confirm button is not a selected state.
            .accessibilityRemoveTraits(.isSelected)
    }
}

extension View {
    /// Adds the quick-edit ✕ (cancel) and ✓ (confirm) circles to a sheet's bar.
    func senkoQuickEditBar(cancelLabel: LocalizedStringKey = "Cancel", confirmLabel: LocalizedStringKey = "Done",
                           confirmDisabled: Bool = false, onCancel: @escaping () -> Void,
                           onConfirm: @escaping () -> Void) -> some View {
        modifier(SenkoQuickEditBar(cancelLabel: cancelLabel, confirmLabel: confirmLabel,
                                   confirmDisabled: confirmDisabled, onCancel: onCancel, onConfirm: onConfirm))
    }
}
