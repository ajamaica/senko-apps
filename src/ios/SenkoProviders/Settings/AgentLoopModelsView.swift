import SwiftUI

@MainActor struct AgentLoopModelsSection: View {
    @Binding var showAddModels: Bool
    @Binding var showAddGroups: Bool
    @ObservedObject private var store = ProviderConfigStore.shared
    @Environment(\.editMode) private var editMode
    private var currentEntries: [ModelEntry] { store.agentLoopModelEntryIds.compactMap { store.entry(for: $0) } }
    private var currentGroups: [ModelGroup] { store.agentLoopGroupIds.compactMap { store.group(for: $0) } }

    var body: some View {
        Section {
            ForEach(currentGroups) { GroupSettingsRow(group: $0) }
                .onDelete(perform: deleteGroups).onMove(perform: moveGroups)
            ForEach(currentEntries) { entry in
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.model.displayName).senkoType(.body, emphasis: true)
                    if let instance = store.instance(for: entry.providerInstanceId) {
                        Text(instance.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? instance.providerType.displayName : instance.label)
                            .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                    }
                    if let detail = ModelPickerInventory.detail(entry) { Text(detail).senkoType(.caption).foregroundStyle(SenkoColor.secondary) }
                    Text(entry.model.provider).senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                }.frame(minHeight: 48)
            }.onDelete(perform: deleteEntries).onMove(perform: moveEntries)
            Menu {
                Button { showAddModels = true } label: { Label("Add Models", systemImage: "plus") }
                if store.modelGroups.contains(where: { !store.agentLoopGroupIds.contains($0.id) }) {
                    Button { showAddGroups = true } label: { Label("Add Groups", systemImage: "plus") }
                }
            } label: { Label("Add", systemImage: "plus").foregroundStyle(SenkoColor.ember) }.frame(minHeight: 48)
        } header: {
            HStack {
                Text("Agent loop"); Spacer()
                if !currentEntries.isEmpty || !currentGroups.isEmpty {
                    Button { editMode?.wrappedValue = editMode?.wrappedValue.isEditing == true ? .inactive : .active } label: {
                        Label(editMode?.wrappedValue.isEditing == true ? AppLocalized("Done") : AppLocalized("Reorder"), systemImage: "arrow.up.arrow.down")
                            .foregroundStyle(SenkoColor.ember)
                    }
                }
            }
        }.listRowBackground(SenkoColor.surface)
    }
    private func moveEntries(from source: IndexSet, to destination: Int) {
        var ids = currentEntries.map(\.id)
        guard source.allSatisfy(ids.indices.contains), (0...ids.count).contains(destination) else { return }
        ids.move(fromOffsets: source, toOffset: destination)
        store.agentLoopModelEntryIds = ids
    }
    private func deleteEntries(at offsets: IndexSet) {
        store.agentLoopModelEntryIds = currentEntries.enumerated().filter { !offsets.contains($0.offset) }.map { $0.element.id }
    }
    private func moveGroups(from source: IndexSet, to destination: Int) {
        var ids = currentGroups.map(\.id)
        guard source.allSatisfy(ids.indices.contains), (0...ids.count).contains(destination) else { return }
        ids.move(fromOffsets: source, toOffset: destination)
        store.agentLoopGroupIds = ids
    }
    private func deleteGroups(at offsets: IndexSet) {
        store.agentLoopGroupIds = currentGroups.enumerated().filter { !offsets.contains($0.offset) }.map { $0.element.id }
    }
}

@MainActor struct AddAgentLoopGroupsSheet: View {
    @ObservedObject private var store = ProviderConfigStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<String> = []
    @State private var submitted = false
    private var available: [ModelGroup] { store.modelGroups.filter { !store.agentLoopGroupIds.contains($0.id) } }
    var body: some View {
        List(available) { group in
            Button {
                if !selected.insert(group.id).inserted { selected.remove(group.id) }
            } label: {
                HStack {
                    GroupSettingsRow(group: group)
                    Spacer()
                    if selected.contains(group.id) { Image(systemName: "checkmark").foregroundStyle(SenkoColor.ember) }
                }
            }.buttonStyle(.plain).accessibilityAddTraits(selected.contains(group.id) ? .isSelected : [])
                .listRowBackground(SenkoColor.surface)
        }
        .senkoSettingsChrome().senkoNavigationTitle(Text("Add Groups"))
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    guard !submitted else { return }
                    submitted = true
                    selected.intersection(Set(available.map(\.id))).sorted().forEach(store.addAgentLoopGroup)
                    dismiss()
                } label: { Label("Add (\(selected.count))", systemImage: "plus") }.disabled(selected.isEmpty || submitted)
            }
        }
    }
}
