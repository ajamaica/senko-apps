import Foundation

/// One render snapshot. Search and presentation never mutate the stored catalog.
@MainActor struct ModelPickerInventory {
    struct Provider: Identifiable {
        let instance: ProviderInstance
        let entries: [ModelEntry]
        var id: String { instance.id }
    }
    struct Member: Identifiable {
        let id: String
        let entry: ModelEntry?
        let reason: String?
    }
    let providers: [Provider]
    let groups: [ModelGroup]
    let featured: [ModelGroup]
    let preferences: [ModelModality]?
    let query: String
    private let store: ProviderConfigStore
    private let config: ModelPickerConfig

    init(store: ProviderConfigStore, config: ModelPickerConfig, query: String,
         voices: @MainActor () -> [ModelEntry] = { ModelEntry.systemTTSVoiceEntries() },
         rank: ([ModelEntry]) -> [ModelEntry] = { ModelReleaseIndex.sorted($0) }) {
        self.store = store; self.config = config; self.query = query
        let preferences = config.effectivePreferModality
        self.preferences = preferences
        let enabled = Set(store.instances.filter(\.isEnabled).map(\.id))
        var candidates = store.modelEntries.filter { entry in
            !entry.isHidden && enabled.contains(entry.providerInstanceId) &&
            (preferences?.isEmpty != false || preferences!.contains { entry.model.capabilities.supportedModalities.isSuperset(of: $0) })
        }
        if preferences?.contains(.audioInput) == true { candidates += [.systemASROnline, .systemASROffline] }
        if preferences?.contains(.audioOutput) == true { candidates += [.systemTTS] + voices() }
        let excluded = config.existingIds?() ?? []
        candidates = candidates.filter {
            !excluded.contains($0.id) && config.candidateFilter?($0) != false &&
            (Self.matches($0.model.displayName, query) || Self.matches($0.model.id, query))
        }
        let byProvider = Dictionary(grouping: candidates, by: \.providerInstanceId)
        var sections: [Provider] = []
        let system = candidates.filter { VoiceProviderResolver.isSystemEntry($0.providerInstanceId) }
        if !system.isEmpty { sections.append(Provider(instance: SystemVoiceProvider.providerInstance, entries: system)) }
        var seen = Set<String>()
        for type in ProviderType.allCases {
            for instance in store.instances where instance.isEnabled && instance.providerType == type {
                guard !VoiceProviderResolver.isSystemEntry(instance.id), seen.insert(instance.id).inserted,
                      let entries = byProvider[instance.id], !entries.isEmpty else { continue }
                sections.append(Provider(instance: instance, entries: rank(entries)))
            }
        }
        providers = sections
        var groups: [ModelGroup] = []
        if config.showGroups {
            switch config.groupScope {
            case .none: break
            case .all: groups = store.modelGroups.filter { Self.matches($0.name, query) }
            case .single(let id):
                if let id, let group = store.group(for: id), Self.matches(group.name, query) || group.memberEntryIds.contains(where: {
                    store.entry(for: $0).map { Self.matches($0.model.displayName, query) } == true
                }) { groups = [group] }
            }
        }
        self.groups = groups
        featured = config.showGroups ? [] : (config.featuredGroupIds?() ?? []).compactMap { store.group(for: $0) }
            .filter { Self.matches($0.name, query) }
    }

    nonisolated static func matches(_ text: String, _ query: String) -> Bool {
        var remaining = ArraySlice(query.lowercased())
        for character in text.lowercased() where remaining.first == character { remaining = remaining.dropFirst() }
        return remaining.isEmpty
    }
    var voiceContext: Bool { preferences?.contains { $0 == .audioInput || $0 == .audioOutput } == true }
    var initialCollapsed: Set<String> { voiceContext ? [] : Set(providers.filter { $0.entries.count > 1 }.map(\.id)) }
    func preview(_ section: Provider) -> ModelEntry {
        guard config.mode == .single, let current = config.currentEntryId?() else { return section.entries[0] }
        let system = VoiceProviderResolver.isSystemEntry(section.id) && VoiceProviderResolver.isSystemEntry(current)
        return section.entries.first { system ? ModelPickerSystem.rowKey($0.id) == ModelPickerSystem.rowKey(current) : $0.id == current }
            ?? section.entries[0]
    }
    func selection(_ entry: ModelEntry, multi: Set<String>) -> ModelPickerSelection.EntryState {
        if config.mode == .multi { return multi.contains(entry.id) ? .selected : .none }
        if VoiceProviderResolver.isSystemEntry(entry.providerInstanceId) {
            return config.currentGroupId?() == nil && VoiceProviderResolver.isSystemEntry(config.currentEntryId?()) &&
                ModelPickerSystem.rowKey(entry.id) == ModelPickerSystem.rowKey(config.currentEntryId?()) ? .selected : .none
        }
        return ModelPickerSelection.entryState(entryId: entry.id, currentEntryId: config.currentEntryId?(), currentGroupId: config.currentGroupId?())
    }
    func member(_ id: String) -> Member {
        let system = ModelPickerSystem.entry(id, outputContext: preferences?.contains(.audioOutput) == true)
        let entry = store.entry(for: id) ?? system
        let reason: String?
        if system != nil && preferences == nil { reason = AppLocalized("unavailable") }
        else if let entry {
            if !entry.displayTraits.requiresCredential { reason = nil }
            else if entry.isHidden { reason = AppLocalized("Hidden") }
            else if let provider = store.instance(for: entry.providerInstanceId) {
                reason = !provider.isEnabled ? AppLocalized("Provider disabled") : provider.hasAnyCredential ? nil : AppLocalized("Not signed in")
            } else { reason = AppLocalized("Provider not found") }
        } else { reason = AppLocalized("Model not found") }
        return Member(id: id, entry: entry, reason: reason)
    }
    func groupDetail(_ group: ModelGroup, showDefault: Bool) -> String {
        let members = group.memberEntryIds.map(member)
        let available = members.filter { $0.reason == nil }.count
        let description: String
        if members.isEmpty { description = AppLocalized("No models") }
        else if config.currentGroupId?() == group.id, let id = config.currentEntryId?(), let active = store.entry(for: id) {
            description = active.model.displayName
        } else if available == members.count {
            description = group.memberEntryIds.lazy.compactMap { store.entry(for: $0) }.first?.model.displayName ?? AppLocalized("\(members.count) models")
        } else { description = available == 0 ? AppLocalized("\(members.count) models · all unavailable") : AppLocalized("\(available)/\(members.count) available") }
        return (showDefault ? [AppLocalized("Default"), description] : [description]).joined(separator: " · ")
    }
    static func detail(_ entry: ModelEntry) -> String? {
        if let subtitle = entry.displayTraits.subtitle { return subtitle }
        let modalities = entry.model.capabilities.supportedModalities
        let output: [(ModelModality, String.LocalizationValue)] = [(.imageOutput, "Creates images"), (.audioOutput, "Speaks"), (.videoOutput, "Creates video")]
        let input: [(ModelModality, String.LocalizationValue)] = [(.imageInput, "Images"), (.audioInput, "Audio"), (.videoInput, "Video"), (.pdfInput, "PDF")]
        let produced = output.filter { modalities.contains($0.0) }
        let parts = (produced.isEmpty ? input.filter { modalities.contains($0.0) } : produced).map { AppLocalized($0.1) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
    static func createGroup(ids: Set<String>, direction: VoiceDirection?, store: ProviderConfigStore) -> ModelEntry? {
        guard !ids.isEmpty else { return nil }
        let baseKey: String.LocalizationValue = direction.map { $0 == .input ? "Voice Input" : "Voice Output" } ?? "New Group"
        let base = AppLocalized(baseKey)
        let names = Set(store.modelGroups.map(\.name))
        var number = 1
        var name = base
        while names.contains(name) { number += 1; name = "\(base) \(number)" }
        let ordered = ids.sorted()
        let group = ModelGroup(name: name, memberEntryIds: ordered)
        store.addGroup(group)
        if direction == .input { store.voiceInputGroupId = group.id }
        if direction == .output { store.voiceOutputGroupId = group.id }
        return store.entry(for: ordered[0]) ?? ModelPickerSystem.entry(ordered[0], outputContext: direction == .output)
    }
}
