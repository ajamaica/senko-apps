import SwiftUI

@MainActor struct ModelGroupDetailView: View {
    let groupId: String
    @ObservedObject private var store = ProviderConfigStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var draftName = ""
    @State private var adding = false
    @State private var deleting = false
    @State private var editMode: EditMode = .inactive
    private var current: ModelGroup? { store.group(for: groupId) }
    private var managed: Bool { groupId.hasPrefix("senko-managed-") }

    var body: some View {
        List {
            if let group = current {
                if managed {
                    Section {
                        HStack(alignment: .top, spacing: 12) {
                            SenkoMark.image(size: .large)
                            Text("Senko keeps this group up to date. Its models and settings are read-only.")
                        }
                    }.listRowBackground(SenkoColor.surface)
                    Section("Models") {
                        ForEach(group.memberEntryIds, id: \.self) { id in
                            if let entry = resolved(id) { member(entry) }
                        }
                    }.listRowBackground(SenkoColor.surface)
                } else {
                    Section("Name") {
                        HStack {
                            TextField("Name", text: $draftName).accessibilityIdentifier("group.name")
                            let name = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !name.isEmpty && name != group.name {
                                Button { apply(.name(name)) } label: { Label("Save", systemImage: "checkmark").foregroundStyle(SenkoColor.ember) }
                                    .buttonStyle(.borderless).frame(minHeight: 48)
                            }
                        }
                    }.listRowBackground(SenkoColor.surface)
                    members(group)
                    routing(group)
                    defaults(group)
                    Section {
                        Button(role: .destructive) { deleting = true } label: {
                            SenkoSettingsRowLabel(title: "Delete Group", symbol: "trash", color: SenkoColor.error)
                        }
                    }.listRowBackground(SenkoColor.surface)
                }
            } else { Text("Group not found").listRowBackground(SenkoColor.surface) }
        }
        .environment(\.editMode, $editMode)
        .senkoSettingsChrome().senkoNavigationTitle(Text(current?.name ?? AppLocalized("Model Groups")))
        .onAppear { draftName = current?.name ?? "" }
        .onChange(of: current?.name) { old, new in
            if draftName == old { draftName = new ?? "" }
        }
        .toolbar {
            if current != nil {
                ToolbarItem(placement: .primaryAction) {
                    Button { UIPasteboard.general.string = "group:" + groupId; SenkoToast.show(AppLocalized("Copied")) } label: {
                        Label("Copy Shortcut Model ID", systemImage: "link")
                    }
                }
            }
        }
        .sheet(isPresented: $adding) { NavigationStack { UnifiedModelPicker(config: addConfiguration) } }
        .alert("Delete Group", isPresented: $deleting) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                guard !managed, current != nil else { return }
                store.removeGroup(groupId); dismiss()
            }
        } message: {
            Text("Delete \(current?.name ?? draftName)? Its default, voice and vision assignments will be cleared. Models are kept.")
        }
    }
    private func resolved(_ id: String) -> ModelEntry? { store.entry(for: id) ?? UnifiedModelPicker.systemEntry(for: id) }
    private func apply(_ edit: ModelGroupEdit) {
        editModelGroup(id: groupId, edit: edit, read: { store.group(for: groupId) }, write: store.updateGroup,
            ceiling: { GroupThinkingPresentation(group: $0, entry: resolved).ceiling })
    }
    private func members(_ group: ModelGroup) -> some View {
        Section {
            ForEach(group.memberEntryIds, id: \.self) { id in
                if let entry = resolved(id) { member(entry) }
                else {
                    HStack {
                        VStack(alignment: .leading) { Text("Unavailable model").senkoType(.body, emphasis: true); Text(id).senkoType(.caption).foregroundStyle(SenkoColor.secondary) }
                        Spacer()
                        Button { apply(.remove([id])) } label: { Label("Remove", systemImage: "trash").foregroundStyle(SenkoColor.error) }
                            .frame(minWidth: 48, minHeight: 48).buttonStyle(.borderless)
                            .accessibilityLabel(Text("Remove \(id)"))
                    }
                }
            }
            .onDelete { offsets in apply(.remove(Set(offsets.filter(group.memberEntryIds.indices.contains).map { group.memberEntryIds[$0] }))) }
            .onMove { offsets, target in
                if let edit = ModelGroupEdit.reordering(displayedIDs: group.memberEntryIds, from: offsets, to: target) { apply(edit) }
            }
            Button { adding = true } label: { SenkoSettingsRowLabel(title: "Add Models", symbol: "plus") }
        } header: {
            HStack {
                Text("Models"); Spacer()
                if !group.memberEntryIds.isEmpty {
                    Button { editMode = editMode.isEditing ? .inactive : .active } label: {
                        Label(editMode.isEditing ? AppLocalized("Done") : AppLocalized("Reorder"), systemImage: editMode.isEditing ? "checkmark" : "arrow.up.arrow.down")
                            .foregroundStyle(SenkoColor.ember)
                    }
                }
            }
        }.listRowBackground(SenkoColor.surface)
    }
    private func member(_ entry: ModelEntry) -> some View {
        let instance = store.instance(for: entry.providerInstanceId)
        let label = instance?.label.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let provider = label.isEmpty ? (instance?.providerType.displayName ?? entry.model.provider) : label
        return HStack(spacing: 12) {
            if entry.providerInstanceId.hasPrefix("__builtin_system_speech__") {
                Image(systemName: entry.displayTraits.iconSymbol).foregroundStyle(SenkoColor.secondary)
            } else {
                Circle().fill(SenkoColor.secondary).frame(width: 8, height: 8).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.model.displayName).senkoType(.body, emphasis: true)
                Text(provider).senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                if instance?.isEnabled == false { Label("Provider disabled", systemImage: "pause.circle").senkoType(.caption).foregroundStyle(SenkoColor.secondary) }
                if let detail = ModelPickerInventory.detail(entry) { Text(detail).senkoType(.caption).foregroundStyle(SenkoColor.secondary) }
            }
        }.opacity(instance?.isEnabled == false ? 0.6 : 1).frame(minHeight: 48)
    }
    private func routing(_ group: ModelGroup) -> some View {
        Section {
            Picker("Strategy", selection: Binding(get: { group.strategy }, set: { apply(.strategy($0)) })) {
                Text("Try in order").tag(RoutingStrategy.fallback)
                Text("Distribute").tag(RoutingStrategy.loadBalance)
            }
            if group.strategy == .fallback {
                Picker("Try another model", selection: Binding(get: { group.fallbackStrategy }, set: { apply(.fallback($0)) })) {
                    Text("Provider issues only").tag(FallbackStrategy.limited)
                    Text("Any error").tag(FallbackStrategy.always)
                }
            }
        } header: { Text("Routing") } footer: {
            if group.strategy == .loadBalance { Text("Requests are shared across the models in this group.") }
            else if group.fallbackStrategy == .always { Text("Try the next model whenever a request fails.") }
            else { Text("Try the next model for provider outages, limits or authentication problems.") }
        }.listRowBackground(SenkoColor.surface)
    }
    private func defaults(_ group: ModelGroup) -> some View {
        let thinking = GroupThinkingPresentation(group: group, entry: resolved)
        return Section("New-chat defaults") {
            Toggle("Reasoning", isOn: Binding(get: { group.defaultThinkingLevel != nil }, set: { apply(.thinkingEnabled($0)) }))
            if let level = group.defaultThinkingLevel {
                Picker("Intensity", selection: Binding(get: { thinking.selection(level) }, set: { apply(.thinking($0)) })) {
                    ForEach(thinking.levels, id: \.self) { Text($0.displayName).tag($0) }
                }
            }
            Toggle("Limit context size", isOn: Binding(get: { group.contextLimitTokens != nil }, set: { apply(.contextEnabled($0)) }))
                .accessibilityIdentifier("group.context-enabled")
            if let value = group.contextLimitTokens {
                SenkoSliderRow("Context limit",
                               value: Binding(get: { Double(GroupContext.index(value)) }, set: { apply(.contextValue(GroupContext.value($0))) }),
                               in: 0...6, step: 1, format: { GroupContext.label(GroupContext.value($0)) })
            }
        }.listRowBackground(SenkoColor.surface)
    }
    private var addConfiguration: ModelPickerConfig {
        let note: String?
        if store.voiceInputGroupId == groupId { note = VoiceDirection.input.filterNote }
        else if store.voiceOutputGroupId == groupId { note = VoiceDirection.output.filterNote }
        else if store.visionGroupId == groupId { note = AppLocalized("Choose models that can understand images.") }
        else { note = nil }
        return ModelPickerConfig(title: "Add Models", mode: .multi, groupScope: .single(groupId),
            candidateFilter: { $0.providerInstanceId != SenkoManaged.instanceID },
            existingIds: { Set(store.group(for: groupId)?.memberEntryIds ?? []) }, headerNote: note,
            showGroups: false, onAddMulti: { apply(.add($0)) })
    }
}
