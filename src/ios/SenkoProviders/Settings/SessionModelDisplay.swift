import Foundation

@MainActor struct SessionModelDisplay {
    let store: ProviderConfigStore
    var draftGroupId: String? = nil

    func displayName(for sessionId: String?) -> String {
        if sessionId == nil, let id = draftGroupId, let group = store.group(for: id) { return group.name }
        guard let sessionId, let binding = store.binding(for: sessionId) else {
            return store.defaultPrimaryGroupId.flatMap(store.group(for:))?.name ?? AppLocalized("No model selected")
        }
        switch binding.primarySource {
        case .directEntry(let id, _): return store.entry(for: id)?.model.displayName ?? id
        case .group(let id, _): return store.group(for: id)?.name ?? "Group"
        }
    }
    func isGroupBound(for sessionId: String?) -> Bool {
        if sessionId == nil, let draftGroupId, store.group(for: draftGroupId) != nil { return true }
        guard let sessionId, let binding = store.binding(for: sessionId) else { return false }
        if case .group = binding.primarySource { return true }
        return false
    }
    func resolvedDetail(for sessionId: String?) -> (providerLabel: String, modelName: String)? {
        guard let entry = resolvedEntry(for: sessionId), let instance = store.instance(for: entry.providerInstanceId) else { return nil }
        return (instance.label, entry.model.displayName)
    }
    func resolvedInstanceAndModel(for sessionId: String?) -> (instance: ProviderInstance, modelId: String)? {
        guard let entry = resolvedEntry(for: sessionId), let instance = store.instance(for: entry.providerInstanceId) else { return nil }
        return (instance, entry.model.id)
    }
    private func resolvedEntry(for sessionId: String?) -> ModelEntry? {
        if sessionId == nil, let draftGroupId, store.group(for: draftGroupId) != nil { return member(of: draftGroupId) }
        if let sessionId, let binding = store.binding(for: sessionId) {
            switch binding.primarySource {
            case .directEntry(let id, _): return store.entry(for: id)
            case .group(_, let id): return store.entry(for: id)
            }
        }
        return store.defaultPrimaryGroupId.flatMap(member(of:))
    }
    private func member(of groupId: String) -> ModelEntry? {
        guard let group = store.group(for: groupId) else { return nil }
        for id in group.memberEntryIds {
            guard let entry = store.entry(for: id), !entry.isHidden,
                  let instance = store.instance(for: entry.providerInstanceId), instance.isEnabled, instance.hasAnyCredential else { continue }
            return entry
        }
        return group.memberEntryIds.first.flatMap(store.entry(for:))
    }
}
