import Foundation

/// Entry edits keep persisted UUID identity separate from routable references.
enum ProviderEntryEdits {
    static func adding(_ entry: ModelEntry, to input: ProviderConfig,
                       infer: (LLMModel) -> LLMModel, now: () -> Date = Date.init) -> ProviderConfig? {
        guard !input.modelEntries.contains(where: { $0.id == entry.id || $0.uuid == entry.uuid }) else { return nil }
        let model = infer(entry.baseModel)
        var output = input
        output.modelEntries.append(copy(entry, uuid: entry.uuid, model: model, modifiedAt: now()))
        return output
    }

    static func updating(_ entry: ModelEntry, in input: ProviderConfig,
                         now: () -> Date = Date.init) -> ProviderConfig? {
        let matches = input.modelEntries.filter { $0.id == entry.id }
        guard let target = matches.first(where: { $0.uuid == entry.uuid }) ?? matches.first,
              !input.modelEntries.contains(where: { $0.uuid == target.uuid && $0.id != target.id }) else { return nil }
        let edited = copy(entry, uuid: target.uuid, model: entry.baseModel, modifiedAt: now())
        var output = input
        // Repeated copies of one stored row must agree, or the last SQLite
        // upsert would erase the edit. Other UUIDs sharing the model stay intact.
        output.modelEntries = input.modelEntries.map { $0.uuid == target.uuid ? edited : $0 }
        return output
    }

    struct Removal {
        let config: ProviderConfig
        let recordIDs: [String]
    }

    static func removing(_ reference: String, from input: ProviderConfig,
                         aliases: [String: String], now: () -> Date = Date.init) -> Removal {
        let index = ProviderCatalogIndex.References(input.modelEntries)
        let key = index.resolve(reference, aliases: aliases)?.id ?? aliases[reference] ?? reference
        let targets = deletionTargets(in: input.modelEntries, aliases: aliases,
            requested: [reference: key], removing: { $0.id == key })
        let references = targets.references
        let date = now()
        var output = input
        output.modelEntries = targets.retainedEntries
        output.modelGroups = input.modelGroups.map { original in
            let removedMembers = Set(original.memberEntryIds).intersection(references)
            guard !removedMembers.isEmpty else { return original }
            var group = original
            group.memberEntryIds.removeAll { references.contains($0) }
            for member in removedMembers {
                group.addedMembers[member] = nil
                group.removedMembers[member] = date
            }
            return group
        }
        output.agentLoopModelEntryIds.removeAll { references.contains($0) }
        var tombstones = Dictionary(input.deletedModelEntries.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        for id in references { tombstones[id] = .init(id: id, deletedAt: date) }
        output.deletedModelEntries = tombstones.values.sorted { $0.id < $1.id }
        return Removal(config: output, recordIDs: targets.recordIDs.sorted())
    }

    struct DeletionTargets {
        let retainedEntries: [ModelEntry]
        let references: Set<String>
        let recordIDs: Set<String>
    }

    /// Both entry and provider deletion use the same reference precedence and
    /// row identities. Historical references are local tombstones; only actual
    /// rows and explicit legacy requests produce cloud-record deletes.
    static func deletionTargets(in entries: [ModelEntry], aliases: [String: String],
                                requested: [String: String] = [:],
                                removing: (ModelEntry) -> Bool) -> DeletionTargets {
        var removed: [ModelEntry] = [], retained: [ModelEntry] = []
        for entry in entries {
            if removing(entry) { removed.append(entry) } else { retained.append(entry) }
        }
        let keys = Set(removed.map(\.id)).union(requested.values)
        var references = keys.union(requested.keys)
        for entry in removed { references.formUnion([entry.uuid, entry.legacyColonCompositeKey]) }
        references.formUnion(aliases.filter { keys.contains($0.value) }.keys)
        let index = ProviderCatalogIndex.References(entries)
        references = references.filter { index.resolve($0, aliases: aliases).map { keys.contains($0.id) } ?? true }
        let candidates = keys.union(removed.map(\.uuid)).union(requested.keys)
        // A legacy composite/alias can also be a surviving row's UUID. Never
        // issue a cloud delete for that row, even when cleaning the old alias.
        let recordIDs = candidates.subtracting(retained.map(\.uuid))
        return DeletionTargets(retainedEntries: retained, references: references, recordIDs: recordIDs)
    }

    private static func copy(_ entry: ModelEntry, uuid: String, model: LLMModel, modifiedAt: Date) -> ModelEntry {
        ModelEntry(uuid: uuid, providerInstanceId: entry.providerInstanceId, model: model,
            overrides: entry.overrides, isCustom: entry.isCustom, isHidden: entry.isHidden, userModifiedAt: modifiedAt)
    }

}
