import Foundation

/// Instance edits return complete snapshots; the store owns publication,
/// credentials, persistence, and asynchronous refresh/sync work.
enum ProviderInstanceEdits {
    struct Addition {
        let config: ProviderConfig
        let refresh: Bool
        let message: String?
    }

    static func adding(_ instance: ProviderInstance, to input: ProviderConfig,
                       appleModels: () -> [LLMModel], oauthModels: (ProviderType) -> [LLMModel],
                       hasManualToken: () -> Bool, voiceEntries: () -> [ModelEntry]) -> Addition {
        var output = input
        output.instances.append(instance)
        let entries: [ModelEntry]
        let refresh: Bool
        let message: String?
        if instance.providerType == .apple {
            entries = appleModels().map { ModelEntry(providerInstanceId: instance.id, model: $0) }
            refresh = false
            message = nil
        } else if instance.credentialType == .oauth {
            let manual = hasManualToken()
            entries = oauthModels(instance.providerType).map { ModelEntry(providerInstanceId: instance.id, model: $0) }
            refresh = manual || instance.providerType == .openRouter
            message = "[ModelList] addInstance (OAuth): instance=\(instance.label) seeded \(entries.count) built-in entries: [\(entries.map { $0.baseModel.id }.prefix(10).joined(separator: ","))]"
        } else {
            // Materialize the voice catalog once; probing by constructing a
            // discarded set also allocated a second set of entry identities.
            entries = voiceEntries()
            refresh = entries.isEmpty || instance.credentialType == .apiKey
            message = entries.isEmpty ? nil : "[ModelList] addInstance (voice): instance=\(instance.label) seeded \(entries.count) mock voice entries: [\(entries.map { $0.baseModel.id }.joined(separator: ","))]"
        }
        output.modelEntries.append(contentsOf: entries)
        return Addition(config: output, refresh: refresh, message: message)
    }

    static func replacing(_ instance: ProviderInstance, in input: ProviderConfig) -> ProviderConfig? {
        guard let index = input.instances.firstIndex(where: { $0.id == instance.id }) else { return nil }
        let previous = input.instances[index]
        var edited = instance
        if previous.customBaseURL != edited.customBaseURL || previous.appendV1Suffix != edited.appendV1Suffix {
            edited.imageEndpointResolved = nil
        }
        var output = input
        output.instances[index] = edited
        return output
    }

    static func resolvingImageEndpoint(_ endpoint: ImageEndpointMode, for id: String,
                                       in input: ProviderConfig) -> ProviderConfig? {
        guard let index = input.instances.firstIndex(where: { $0.id == id }),
              input.instances[index].imageEndpointResolved != endpoint else { return nil }
        var output = input
        output.instances[index].imageEndpointResolved = endpoint
        return output
    }

    static func reordering(_ ids: [String], in input: ProviderConfig) -> ProviderConfig {
        let byID = Dictionary(input.instances.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        var selected = Set<String>()
        var output = input
        output.instances = ids.compactMap { id in
            guard let instance = byID[id], selected.insert(id).inserted else { return nil }
            return instance
        } + input.instances.filter { !selected.contains($0.id) }
        return output
    }

    struct Removal {
        let config: ProviderConfig
        let entryIDs: Set<String>
        let groupIDs: Set<String>
    }

    static func removing(_ id: String, from input: ProviderConfig,
                         aliases: [String: String] = [:], now: () -> Date = Date.init) -> Removal {
        let targets = ProviderEntryEdits.deletionTargets(in: input.modelEntries, aliases: aliases,
            removing: { $0.providerInstanceId == id })
        let entries = targets.references
        let groups = Set(input.modelGroups.filter {
            !$0.memberEntryIds.isEmpty && Set($0.memberEntryIds).isSubset(of: entries)
        }.map(\.id))
        let removedAt = now()
        var output = input
        output.instances.removeAll { $0.id == id }
        output.modelEntries = targets.retainedEntries
        output.modelGroups = input.modelGroups.compactMap { original in
            guard !groups.contains(original.id) else { return nil }
            let removed = Set(original.memberEntryIds).intersection(entries)
            guard !removed.isEmpty else { return original }
            var group = original
            group.memberEntryIds.removeAll { removed.contains($0) }
            for member in removed {
                group.addedMembers[member] = nil
                group.removedMembers[member] = removedAt
            }
            return group
        }
        output.agentLoopModelEntryIds.removeAll { entries.contains($0) }
        ProviderGroupEdits.removeReferences(to: groups, from: &output)
        stamp([id], in: &output.deletedInstances, now: now)
        stamp(entries, in: &output.deletedModelEntries, now: now)
        stamp(groups, in: &output.deletedModelGroups, now: now)
        return Removal(config: output, entryIDs: targets.recordIDs, groupIDs: groups)
    }

    private static func stamp(_ ids: Set<String>, in list: inout [ProviderConfigTombstone], now: () -> Date) {
        guard !ids.isEmpty else { return }
        let date = now()
        var byID = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        for id in ids { byID[id] = ProviderConfigTombstone(id: id, deletedAt: date) }
        list = Array(byID.values)
    }
}
