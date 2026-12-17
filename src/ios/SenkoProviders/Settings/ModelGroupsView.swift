import SwiftUI

@MainActor struct ModelGroupsView: View {
    @ObservedObject private var store = ProviderConfigStore.shared
    @State private var newGroupName = ""
    @State private var editingGroupId: String?
    @State private var pendingDeleteGroup: ModelGroup?
    @State private var showCreateGroup = false
    @State private var showAddModels = false
    @State private var showAddGroups = false
    @State private var syncing = false
    @State private var editMode: EditMode = .inactive
    @AppStorage("cloudSync.v2.enabled") private var cloudEnabled = false

    var body: some View {
        List {
            Section { Text("Group models to choose how Senko routes a request.").senkoType(.caption).foregroundStyle(SenkoColor.secondary) }
                .listRowBackground(SenkoColor.surface)
            Section {
                if store.modelGroups.isEmpty {
                    VStack(spacing: 12) {
                        SenkoMark.image(size: .display)
                        Text("Create a group, then add the models it should use.").foregroundStyle(SenkoColor.secondary)
                    }.frame(maxWidth: .infinity).padding(.vertical)
                }
                ForEach(store.modelGroups) { group in
                    Button { editingGroupId = group.id } label: { GroupSettingsRow(group: group) }
                        .buttonStyle(.plain)
                        .deleteDisabled(group.id.hasPrefix("senko-managed-"))
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            if !group.id.hasPrefix("senko-managed-") {
                                Button(role: .destructive) { pendingDeleteGroup = group } label: { Label("Delete", systemImage: "trash") }
                                Button { editingGroupId = group.id } label: { Label("Edit", systemImage: "pencil") }
                            }
                        }
                }.onDelete(perform: deleteGroups).onMove(perform: moveGroups)
            } header: {
                HStack { Text("Model Groups"); Spacer(); if !store.modelGroups.isEmpty { reorderButton } }
            }.listRowBackground(SenkoColor.surface)
            if !store.modelGroups.isEmpty {
                Section {
                    DisclosureGroup("Default groups") {
                        GroupSlotPicker(label: "New chats", selection: $store.defaultPrimaryGroupId)
                        GroupSlotPicker(label: "Titles & summaries", selection: $store.defaultSubGroupId)
                        GroupSlotPicker(label: "Speech recognition", selection: $store.voiceInputGroupId, voiceDirection: .input)
                        GroupSlotPicker(label: "Spoken replies", selection: $store.voiceOutputGroupId, voiceDirection: .output)
                        GroupSlotPicker(label: "Image understanding", selection: $store.visionGroupId, isVision: true)
                    }
                }.listRowBackground(SenkoColor.surface)
            }
            AgentLoopModelsSection(showAddModels: $showAddModels, showAddGroups: $showAddGroups)
        }
        .environment(\.editMode, $editMode)
        .senkoSettingsChrome().senkoNavigationTitle(Text("Model Groups"))
        .navigationDestination(isPresented: Binding(get: { editingGroupId != nil }, set: { if !$0 { editingGroupId = nil } })) {
            if let id = editingGroupId { ModelGroupDetailView(groupId: id) }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button { newGroupName = ""; showCreateGroup = true } label: { Label("New Group", systemImage: "plus") }
                    if cloudEnabled {
                        Button { Task { await forceSyncGroups() } } label: { Label("Sync with iCloud", systemImage: "arrow.triangle.2.circlepath") }.disabled(syncing)
                    }
                } label: { Label("Add group", systemImage: "plus") }.accessibilityIdentifier("models.addMenu")
            }
        }
        .alert("New Group", isPresented: $showCreateGroup) {
            TextField("Name", text: $newGroupName)
            Button("Cancel", role: .cancel) {}
            Button { createGroup() } label: { Label("Create", systemImage: "plus") }
        }
        .alert("Delete Group", isPresented: Binding(get: { pendingDeleteGroup != nil }, set: { if !$0 { pendingDeleteGroup = nil } })) {
            Button("Cancel", role: .cancel) { pendingDeleteGroup = nil }
            Button("Delete", role: .destructive) {
                if let group = pendingDeleteGroup { store.removeGroup(group.id) }
                pendingDeleteGroup = nil
            }
        } message: {
            if let group = pendingDeleteGroup { Text("Delete \(group.name)? Its default, voice and vision assignments will be cleared. Models are kept.") }
        }
        .sheet(isPresented: $showAddModels) { NavigationStack { UnifiedModelPicker(config: .agentLoopAddModels()) } }
        .sheet(isPresented: $showAddGroups) { NavigationStack { AddAgentLoopGroupsSheet() } }
    }
    private var reorderButton: some View {
        Button { editMode = editMode.isEditing ? .inactive : .active } label: {
            Label(editMode.isEditing ? AppLocalized("Done") : AppLocalized("Reorder"), systemImage: editMode.isEditing ? "checkmark" : "arrow.up.arrow.down")
                .foregroundStyle(SenkoColor.ember)
        }
    }
    private func createGroup() {
        let name = newGroupName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let group = ModelGroup(name: name, memberEntryIds: [])
        store.addGroup(group)
        if store.modelGroups.count == 1 { store.defaultPrimaryGroupId = group.id }
        editingGroupId = group.id
        showCreateGroup = false
    }
    private func deleteGroups(at offsets: IndexSet) {
        guard let index = offsets.first, store.modelGroups.indices.contains(index) else { return }
        let group = store.modelGroups[index]
        guard !group.id.hasPrefix("senko-managed-") else { return }
        pendingDeleteGroup = group
    }
    private func moveGroups(from source: IndexSet, to destination: Int) {
        var ids = store.modelGroups.map(\.id)
        guard source.allSatisfy(ids.indices.contains), (0...ids.count).contains(destination) else { return }
        ids.move(fromOffsets: source, toOffset: destination)
        store.reorderGroups(ids)
    }
    private func forceSyncGroups() async {
        guard !syncing else { return }
        syncing = true
        _ = await ForceSyncHelper.markProvidersDirty()
        _ = await ForceSyncHelper.bidirectionalSync(recordTypes: ["ProviderConfig", "ProviderConfigV2", "ProviderInstanceV3", "ProviderModelEntryV3", "ProviderModelGroupV3", "ProviderThinkingRuleV3"])
        syncing = false
        SenkoToast.show(AppLocalized("Syncing providers via iCloud"))
    }
}

@MainActor struct GroupSettingsRow: View {
    let group: ModelGroup
    @ObservedObject private var store = ProviderConfigStore.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(group.name).senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink)
                Spacer(minLength: 8)
                ForEach(Array(glyphs.prefix(2).enumerated()), id: \.offset) { _, glyph in
                    Image(systemName: glyph.1).foregroundStyle(glyph.3 ? SenkoColor.ember : SenkoColor.secondary)
                        .accessibilityLabel(Text(glyph.2))
                }
            }
            HStack {
                if group.id == store.defaultPrimaryGroupId { Text("Primary").foregroundStyle(SenkoColor.ember) }
                if group.id == store.defaultSubGroupId { Text("Secondary").foregroundStyle(SenkoColor.ember) }
                if group.id.hasPrefix("senko-managed-") { SenkoMark.image(size: .inline); Text("Managed by Senko") }
                else { Text(group.strategy == .fallback ? AppLocalized("Try in order") : AppLocalized("Distribute")) }
                if group.memberEntryIds.count == 1 { Text("1 model") }
                else { Text("\(group.memberEntryIds.count) models") }
            }.senkoType(.caption).foregroundStyle(SenkoColor.secondary)
            let summary = Self.summary(group, store: store)
            if summary != group.name { Text(summary).senkoType(.caption).foregroundStyle(SenkoColor.secondary) }
        }.frame(minHeight: 48).contentShape(Rectangle())
    }
    static func summary(_ group: ModelGroup, store: ProviderConfigStore) -> String {
        guard !group.memberEntryIds.isEmpty else { return AppLocalized("No models") }
        let names = group.memberEntryIds.prefix(3).map { store.entry(for: $0)?.model.displayName ?? UnifiedModelPicker.systemEntry(for: $0)?.model.displayName ?? $0 }
        let extra = group.memberEntryIds.count - names.count
        return names.joined(separator: ", ") + (extra > 0 ? " +\(extra)" : "")
    }
    private var glyphs: [(ModelModality, String, LocalizedStringKey, Bool)] {
        let union = group.memberEntryIds.compactMap { store.entry(for: $0) ?? UnifiedModelPicker.systemEntry(for: $0) }
            .reduce(ModelModality()) { $0.union($1.model.modalityOverride ?? $1.model.capabilities.supportedModalities) }
        let choices: [(ModelModality, String, LocalizedStringKey, Bool)] = [
            (.videoOutput, "video", "Creates video", true), (.imageOutput, "photo", "Creates images", true),
            (.audioOutput, "speaker.wave.2", "Speaks", true), (.audioInput, "mic", "Audio", false),
            (.videoInput, "video", "Video", false), (.imageInput, "photo", "Images", false),
            (.pdfInput, "doc", "PDF", false), (.textOutput, "text.bubble", "Text", true)]
        return choices.filter { union.contains($0.0) }
    }
}
