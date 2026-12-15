import SwiftUI

@MainActor struct SessionModelPicker: View {
    @ObservedObject private var store = ProviderConfigStore.shared
    @StateObject private var selection: SessionModelSelection
    @Environment(\.dismiss) private var dismiss

    init(sessionId: String?, ensureSessionId: (() async -> String)? = nil) {
        _selection = StateObject(wrappedValue: SessionModelSelection(sessionId: sessionId, ensureSessionId: ensureSessionId))
    }
    var body: some View {
        UnifiedModelPicker(config: configuration)
            .safeAreaInset(edge: .bottom) {
                if selection.isBinding {
                    HStack { SenkoSpinner(); Text("Switching model…") }
                        .padding().frame(maxWidth: .infinity).background(.regularMaterial)
                }
            }
            .alert("Use this model for chat?", isPresented: Binding(get: { selection.confirmation != nil }, set: { if !$0 { selection.clearConfirmation() } }), presenting: selection.confirmation) { pending in
                Button("Choose another model", role: .cancel) { selection.clearConfirmation() }
                Button { selection.acceptConfirmation(pending) } label: { Label("Use anyway", systemImage: "checkmark") }
            } message: { pending in
                Text("\(pending.entry.model.displayName) creates \(pending.output). Chat tasks usually need a text model. Add it to the agent loop for specialist tasks.")
            }
            .onAppear { selection.activate(); selection.onCompletion { [dismiss] in dismiss() } }
            .onDisappear { selection.cancel() }
    }
    private var configuration: ModelPickerConfig {
        ModelPickerConfig(mode: .single, groupScope: .all, isDisabled: { _ in selection.isBinding }, showGroups: false,
            featuredGroupIds: { ModelPickerSelection.chatGroupIds(currentGroupId: selection.currentGroupId, defaultGroupId: store.defaultPrimaryGroupId) },
            dismissOnSelect: false, currentEntryId: { selection.currentEntryId }, currentGroupId: { selection.currentGroupId },
            onSelect: { selection.choose($0) }, onSelectGroup: { selection.choose($0) }, onSelectInGroup: { selection.choose($0, in: $1) })
    }
}
