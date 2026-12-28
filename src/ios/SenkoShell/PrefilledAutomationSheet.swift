import SwiftUI

/// The automation editor opened from a "make this a routine" suggestion, with the name and prompt filled in.
struct PrefilledAutomationSheet: View {
    let automation: SenkoAutomation
    @Environment(\.dismiss) private var dismiss
    @State private var sideRail = WindowMetrics.hasSideRail()

    var body: some View {
        NavigationStack {
            AutomationEditorView(automation: automation)
                .toolbar {
                    if !sideRail {
                        ToolbarItem(placement: .cancellationAction) { closeButton }
                    }
                }
                .sideRailActions(sideRail) { closeButton }
                .tracksSideRail($sideRail)
        }
        .environment(\.closeSettings, dismiss)
    }

    private var closeButton: some View {
        Button { dismiss() } label: { SenkoCircleLabel(symbol: "xmark") }
            .buttonStyle(.senkoCircle).accessibilityLabel(Text(AppLocalized("Close")))
    }
}
