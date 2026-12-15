import Foundation

/// Build a complete group edit before publishing it or persisting its sync state.
enum ProviderGroupEdits {
    enum Edit {
        case append(ModelGroup)
        case replace(ModelGroup)
        case reorder([String])
        case remove(String)
    }

    /// A missing replacement is the only no-op. Other commands retain their
    /// write contract, including repeated deletes and unchanged ordering.
    static func applying(_ edit: Edit, to input: ProviderConfig,
                         now: @autoclosure () -> Date = Date()) -> ProviderConfig? {
        var output = input
        switch edit {
        case .append(let group):
            output.modelGroups.append(group)
        case .replace(let group):
            guard let index = input.modelGroups.firstIndex(where: { $0.id == group.id }) else { return nil }
            output.modelGroups[index] = mergingMembers(group, prior: input.modelGroups[index], now: now())
        case .reorder(let ids):
            let byID = Dictionary(input.modelGroups.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
            var selected = Set<String>()
            output.modelGroups = ids.compactMap { id in
                guard let group = byID[id], selected.insert(id).inserted else { return nil }
                return group
            } + input.modelGroups.filter { !selected.contains($0.id) }
        case .remove(let id):
            output.modelGroups.removeAll { $0.id == id }
            removeReferences(to: [id], from: &output)
            var tombstones = Dictionary(input.deletedModelGroups.map { ($0.id, $0) },
                                        uniquingKeysWith: { _, last in last })
            tombstones[id] = ProviderConfigTombstone(id: id, deletedAt: now())
            output.deletedModelGroups = Array(tombstones.values)
        }
        return output
    }

    /// Explicit group deletion and provider cascades must repair the same current
    /// selections. Historical session bindings deliberately retain their source.
    static func removeReferences(to ids: Set<String>, from config: inout ProviderConfig) {
        let selections: [WritableKeyPath<ProviderConfig, String?>] = [
            \.defaultPrimaryGroupId, \.defaultSubGroupId, \.voiceInputGroupId,
            \.voiceOutputGroupId, \.visionGroupId
        ]
        for selection in selections {
            if let id = config[keyPath: selection], ids.contains(id) { config[keyPath: selection] = nil }
        }
        config.agentLoopGroupIds.removeAll { ids.contains($0) }
    }

    private static func mergingMembers(_ edited: ModelGroup, prior: ModelGroup, now: Date) -> ModelGroup {
        let before = Set(prior.memberEntryIds)
        let after = Set(edited.memberEntryIds)
        var result = edited
        result.addedMembers = dates(for: after, changed: after.subtracting(before),
                                   prior: prior.addedMembers, supplied: edited.addedMembers, now: now)
        // Retain historical removals even when the member is absent from both
        // lists; their timestamps prevent stale peers from resurrecting it.
        let absent = Set(prior.removedMembers.keys).union(edited.removedMembers.keys)
            .union(before).subtracting(after)
        result.removedMembers = dates(for: absent, changed: before.subtracting(after),
                                     prior: prior.removedMembers, supplied: edited.removedMembers, now: now)
        return result
    }

    private static func dates(for ids: Set<String>, changed: Set<String>,
                              prior: [String: Date], supplied: [String: Date], now: Date) -> [String: Date] {
        Dictionary(uniqueKeysWithValues: ids.compactMap { id in
            let date = changed.contains(id) ? now : supplied[id] ?? prior[id]
            return date.map { (id, $0) }
        })
    }
}
