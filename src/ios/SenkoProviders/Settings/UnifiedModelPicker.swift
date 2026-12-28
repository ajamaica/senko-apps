import SwiftUI

@MainActor struct UnifiedModelPicker: View {
    let config: ModelPickerConfig
    @ObservedObject private var store = ProviderConfigStore.shared
    @ObservedObject private var roster = SystemVoiceRoster.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var query = ""
    @State private var selected: Set<String> = []
    @State private var expandedProviders: Set<String> = []
    @State private var expanded: Set<String> = []
    @State private var submitted = false
    @State private var destination: Destination?
    private struct Destination: Identifiable {
        enum Content { case test(ModelEntry), manage, create }
        let id = UUID()
        let content: Content
    }
    var body: some View {
        let inventory = ModelPickerInventory(store: store, config: config, query: query)
        List {
            if let note = config.headerNote {
                Section {
                    Text(note)
                        .senkoType(.footnote)
                        .foregroundStyle(SenkoColor.secondary)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: SenkoSpace.s0, leading: SenkoSpace.s4, bottom: SenkoSpace.s0, trailing: SenkoSpace.s4))
                }
            }
            if let recommended = inventory.featured.first(where: { $0.id == store.defaultPrimaryGroupId }) {
                Section { group(recommended, inventory: inventory, expandable: false) }
            }
            let remaining = inventory.featured.filter { $0.id != store.defaultPrimaryGroupId }
            if !remaining.isEmpty { Section { ForEach(remaining) { group($0, inventory: inventory, expandable: false) } } }
            if config.showGroups && !inventory.groups.isEmpty {
                Section {
                    ForEach(inventory.groups) { group($0, inventory: inventory, expandable: true) }
                } header: {
                    HStack {
                        Text("Model Groups"); Spacer()
                        Button { destination = .init(content: .manage) } label: { Label("Manage", systemImage: "slider.horizontal.3") }
                            .accessibilityIdentifier("picker.manage-groups")
                    }
                } footer: {
                    if query.isEmpty {
                        switch config.groupScope {
                        case .all: Text("A group chooses a model using its saved strategy.")
                        case .single: Text("Choose a group that supports this audio task.")
                        case .none: EmptyView()
                        }
                    }
                }
            }
            ForEach(inventory.providers) { provider in providerSection(provider, inventory: inventory) }
            if inventory.providers.isEmpty && inventory.groups.isEmpty && inventory.featured.isEmpty {
                VStack(spacing: 12) {
                    if query.isEmpty { SenkoMark.image(size: .emptyState) }
                    else { Image(systemName: "magnifyingglass").senkoIcon(SenkoIconSize.display).foregroundStyle(SenkoColor.secondary) }
                    Text(query.isEmpty ? AppLocalized("No models available") : AppLocalized("No matching models"))
                }.frame(maxWidth: .infinity).padding(.vertical, 24).listRowBackground(Color.clear)
            }
            if config.showCreateGroup {
                Section {
                    Button { destination = .init(content: .create) } label: { Label("Create Group", systemImage: "plus") }
                        .accessibilityIdentifier("picker.create-group")
                }
            }
        }
        .senkoSettingsPage()
        .senkoNavigationTitle(Text(config.title))
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search models")
        .toolbar {
            if config.mode == .multi {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.accessibilityIdentifier("picker.cancel") }
                ToolbarItem(placement: .confirmationAction) {
                    Button { confirm() } label: { Label("Add (\(selected.count))", systemImage: "plus") }
                        .disabled(selected.isEmpty || submitted).accessibilityIdentifier("picker.confirm")
                }
            }
        }
        .modifier(PickerCloseButton(isActive: config.mode == .single))
        .sheet(item: $destination) { target in
            switch target.content {
            case .test(let entry): ModelQuickTestSheet(entry: entry)
            case .manage:
                NavigationStack { ModelGroupsView().toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { destination = nil } } } }
            case .create: NavigationStack { UnifiedModelPicker(config: creationConfig) }
            }
        }
        .onAppear {
            SystemVoiceCatalog.startObservingVoiceChanges()
        }
    }
    private var creationConfig: ModelPickerConfig {
        var child = ModelPickerConfig(title: "Create Group", mode: .multi, explicitPreferModality: config.createGroupDirection.map { [$0 == .input ? .audioInput : .audioOutput] }, groupScope: .none, headerNote: config.createGroupDirection?.filterNote, showGroups: false)
        child.onAddMulti = { ids in
            guard let entry = ModelPickerInventory.createGroup(ids: ids, direction: config.createGroupDirection, store: store) else { return }
            config.onSelect?(entry)
            dismiss()
        }
        return child
    }
    private func confirm() {
        guard !submitted, !selected.isEmpty else { return }
        submitted = true
        config.onAddMulti?(selected)
        dismiss()
    }
    private func toggle(_ id: String, groups: Bool) {
        withSenkoAnimation(.standard, reduceMotion: reduceMotion) {
            if groups { if !expanded.insert(id).inserted { expanded.remove(id) } }
            else { if !expandedProviders.insert(id).inserted { expandedProviders.remove(id) } }
        }
    }
    private func select(_ entry: ModelEntry) {
        guard config.isDisabled?(entry) != true else { return }
        if config.mode == .multi {
            if !selected.insert(entry.id).inserted { selected.remove(entry.id) }
        } else {
            config.onSelect?(entry)
            if config.dismissOnSelect { dismiss() }
        }
    }
    private func copy(_ value: String) { UIPasteboard.general.string = value; SenkoToast.show(AppLocalized("Copied")) }
    @ViewBuilder private func entryActions(_ entry: ModelEntry) -> some View {
        Button { destination = .init(content: .test(entry)) } label: { Label("Test model", systemImage: "play.circle") }
        Button { copy(entry.model.id) } label: { Label("Copy model ID", systemImage: "doc.on.doc") }
        Button { copy("entry:" + entry.compositeKey) } label: { Label("Copy Shortcut Model ID", systemImage: "link") }
    }
    private func group(_ group: ModelGroup, inventory: ModelPickerInventory, expandable: Bool) -> some View {
        let current = config.currentGroupId?() == group.id
        let isDefault = (config.defaultGroupId?() ?? store.defaultPrimaryGroupId) == group.id
        let recommended = group.id == ModelPickerSelection.managedDefaultGroupId
        return Group {
            HStack(spacing: 4) {
                Button {
                    config.onSelectGroup?(group)
                    if config.dismissOnSelect { dismiss() }
                } label: {
                    PickerChoiceRow(title: group.name, detail: inventory.groupDetail(group, showDefault: isDefault),
                        selected: current, recommended: recommended, symbol: recommended ? nil : "square.stack.3d.up")
                }.buttonStyle(.plain).accessibilityIdentifier("picker.group." + group.id)
                    .accessibilityAddTraits(current ? .isSelected : [])
                    .contextMenu { Button { copy("group:" + group.id) } label: { Label("Copy Shortcut Model ID", systemImage: "link") } }
                    .accessibilityAction(named: Text("Copy Shortcut Model ID")) { copy("group:" + group.id) }
                if expandable {
                    Button { toggle(group.id, groups: true) } label: { Image(systemName: expanded.contains(group.id) ? "chevron.up" : "chevron.down").frame(width: 48, height: 48) }
                        .buttonStyle(.borderless).accessibilityLabel(expanded.contains(group.id) ? AppLocalized("Collapse Group") : AppLocalized("Expand Group")).accessibilityIdentifier("picker.expand-group." + group.id)
                }
            }
            if expandable && expanded.contains(group.id) {
                ForEach(group.memberEntryIds, id: \.self) { id in
                    let member = inventory.member(id)
                    if let entry = member.entry, member.reason == nil {
                        let sameEntry = entry.id == config.currentEntryId?() || (VoiceProviderResolver.isSystemEntry(entry.providerInstanceId) && VoiceProviderResolver.isSystemEntry(config.currentEntryId?()) && ModelPickerSystem.rowKey(entry.id) == ModelPickerSystem.rowKey(config.currentEntryId?()))
                        let active = current && sameEntry
                        let unavailable = config.isDisabled?(entry) == true
                        let detail = [ModelPickerInventory.detail(entry), unavailable ? AppLocalized("unavailable") : nil].compactMap { $0 }.joined(separator: " · ")
                        Button {
                            guard !unavailable else { return }
                            if let onSelectInGroup = config.onSelectInGroup { onSelectInGroup(entry, group) } else { config.onSelect?(entry) }
                            if config.dismissOnSelect { dismiss() }
                        } label: { PickerChoiceRow(title: entry.model.displayName, detail: detail.isEmpty ? nil : detail, selected: active, symbol: entry.displayTraits.iconSymbol, tint: entry.displayTraits.tint) }
                            .buttonStyle(.plain).disabled(unavailable).opacity(unavailable ? 0.45 : 1).padding(.leading, 16).accessibilityIdentifier("picker.member." + group.id + "." + id)
                            .accessibilityAddTraits(active ? .isSelected : [])
                            .contextMenu { entryActions(entry) }
                            .accessibilityActions { entryActions(entry) }
                    } else {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(member.entry?.model.displayName ?? id)
                            Text(member.reason ?? AppLocalized("unavailable")).senkoType(.caption).accessibilityIdentifier("picker.unavailable." + id)
                        }.foregroundStyle(SenkoColor.secondary).padding(.leading, 16).frame(minHeight: 48)
                    }
                }
            }
        }
    }
    private func providerSection(_ provider: ModelPickerInventory.Provider, inventory: ModelPickerInventory) -> some View {
        let canFold = !inventory.voiceContext && provider.entries.count > ModelPickerInventory.foldThreshold && query.isEmpty
        let collapsed = canFold && !expandedProviders.contains(provider.id)
        let visibleEntries = collapsed ? inventory.previewEntries(provider) : provider.entries
        return Section(provider.instance.label) {
            ForEach(visibleEntries) { entry in
                let state = inventory.selection(entry, multi: selected)
                let unavailable = config.isDisabled?(entry) == true
                let isDefault = config.defaultEntryId?() == entry.id
                let isSenko = entry.providerInstanceId == SenkoManaged.instanceID
                let parts = [
                    isDefault ? AppLocalized("Default") : nil,
                    state == .inUse ? AppLocalized("Active") : nil,
                    ModelPickerInventory.detail(entry),
                    unavailable ? AppLocalized("unavailable") : nil,
                ].compactMap { $0 }
                Button { select(entry) } label: {
                    PickerChoiceRow(title: entry.model.displayName, detail: parts.isEmpty ? nil : parts.joined(separator: " · "),
                                    selected: state == .selected, recommended: isSenko,
                                    symbol: isSenko ? nil : entry.displayTraits.iconSymbol, tint: entry.displayTraits.tint)
                }.buttonStyle(.plain).disabled(unavailable).opacity(unavailable ? 0.45 : 1)
                    .accessibilityIdentifier("picker.entry." + entry.id).accessibilityAddTraits(state == .selected ? .isSelected : [])
                    .contextMenu { entryActions(entry) }.accessibilityActions { entryActions(entry) }
            }
            if canFold {
                Button { toggle(provider.id, groups: false) } label: {
                    Label(collapsed ? String(format: AppLocalized("Show %lld models"), provider.entries.count) : AppLocalized("Show fewer"), systemImage: collapsed ? "chevron.down" : "chevron.up")
                }.accessibilityIdentifier("picker.expand-provider." + provider.id)
            }
        }
    }
}

private struct PickerChoiceRow: View {
    let title: String
    let detail: String?
    let selected: Bool
    var recommended = false
    var symbol: String?
    var tint: Color = .secondary
    var body: some View {
        HStack(spacing: 12) {
            if recommended { SenkoMark.image(size: .large).foregroundStyle(SenkoColor.ember).accessibilityHidden(true) }
            else if let symbol { Image(systemName: symbol).foregroundStyle(tint).frame(width: 24).accessibilityHidden(true) }
            VStack(alignment: .leading, spacing: 4) {
                Text(title).foregroundStyle(SenkoColor.ink)
                if let detail { Text(detail).senkoType(.caption).foregroundStyle(SenkoColor.secondary) }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if selected { Image(systemName: "checkmark").foregroundStyle(SenkoColor.ember).accessibilityHidden(true) }
        }.frame(minHeight: 48).contentShape(Rectangle()).accessibilityElement(children: .combine)
    }
}

/// The single-choice picker's close button: an ✕ in the bar, or in iPhone Duo's outer-display side rail when it shows
/// (see `sideRailActions`). Kept in its own modifier so the picker's state stays out of the rail tracking.
private struct PickerCloseButton: ViewModifier {
    let isActive: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var sideRail = WindowMetrics.hasSideRail()

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if isActive && !sideRail { closeButton }
                }.sharedBackgroundVisibility(.hidden)
            }
            .sideRailActions(isActive && sideRail) { closeButton }
            .tracksSideRail($sideRail)
    }

    private var closeButton: some View {
        Button { dismiss() } label: { SenkoCircleLabel(symbol: "xmark") }
            .buttonStyle(.senkoCircle).accessibilityLabel("Done").accessibilityIdentifier("picker.done")
    }
}
