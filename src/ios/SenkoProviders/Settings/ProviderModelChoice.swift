import SwiftUI

@MainActor struct ProviderAddedModelsView: View {
    let instance: ProviderInstance
    let onDone: () -> Void
    var justAdded = true
    @ObservedObject private var store = ProviderConfigStore.shared
    @State private var loading = true
    @State private var addingModel = false
    private var entries: [ModelEntry] {
        store.visibleEntries(for: instance.id).filter { $0.model.capabilities.supportedModalities.contains(.textOutput) }
    }
    var body: some View {
        List {
            Section {
                Text(justAdded ? "Choose a model for new chats." : "Change the model for new chats.")
                Text("Existing chats keep their model. You can change it from the chat title.").senkoType(.caption).foregroundStyle(SenkoColor.secondary)
            }
            Section(instance.label) {
                ForEach(entries) { entry in
                    Button { store.useAsDefault(entry); onDone() } label: {
                        Label(entry.model.displayName.isEmpty ? entry.model.id : entry.model.displayName, systemImage: "bubble").frame(minHeight: 48)
                    }
                }
                if loading { SenkoSpinner().frame(maxWidth: .infinity) }
                else if entries.isEmpty { Text("No chat models yet. Refresh the list or add a model ID. Choose voice services in voice settings.").foregroundStyle(SenkoColor.secondary) }
            }
            Section {
                Button { Task { loading = true; await store.refreshModels(for: instance); loading = false } } label: { Label("Refresh", systemImage: "arrow.clockwise") }.disabled(loading)
                if instance.providerType != .apple {
                    Button { addingModel = true } label: { Label("Add model manually", systemImage: "plus") }
                }
                Button(action: onDone) { Label("Keep current model", systemImage: "arrow.forward") }
            }
        }.senkoSettingsPage()
        .sheet(isPresented: $addingModel) { AddCustomModelSheet(instanceId: instance.id) }
        .task {
            defer { loading = false }
            for _ in 0..<20 {
                if !store.entries(for: instance.id).isEmpty || Task.isCancelled { return }
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            }
        }
    }
}

@MainActor struct SenkoDefaultModelPicker: View {
    @ObservedObject private var store = ProviderConfigStore.shared
    @Environment(\.dismiss) private var dismiss

    private var excludedSlotGroupIds: Set<String> {
        Set([store.voiceInputGroupId, store.voiceOutputGroupId, store.visionGroupId].compactMap { $0 })
    }

    private var defaultGroup: ModelGroup? {
        store.defaultPrimaryGroupId.flatMap { store.group(for: $0) }
    }

    private var currentEntryId: String? {
        guard let group = defaultGroup else { return nil }
        return group.memberEntryIds.first { id in
            guard let entry = store.entry(for: id), !entry.isHidden,
                  let instance = store.instance(for: entry.providerInstanceId), instance.isEnabled else { return false }
            return true
        } ?? group.memberEntryIds.first
    }

    var body: some View {
        let excluded = excludedSlotGroupIds
        UnifiedModelPicker(config: .init(
            title: "Default model",
            mode: .single,
            groupScope: .all,
            candidateFilter: ModelPickerSelection.isChatCapable,
            groupFilter: { ModelPickerSelection.isSelectableChatGroup($0, excludedSlotIds: excluded) },
            headerNote: AppLocalized("Applies to new chats only."),
            showGroups: true,
            currentEntryId: { currentEntryId },
            currentGroupId: { ModelPickerSelection.effectiveGroupId(store.defaultPrimaryGroupId, groups: store.modelGroups) },
            onSelect: { store.useAsDefault($0); dismiss() },
            onSelectGroup: { store.defaultPrimaryGroupId = $0.id; dismiss() },
            onSelectInGroup: { entry, _ in store.useAsDefault(entry); dismiss() }
        ))
    }
}
