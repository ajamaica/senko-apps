import Foundation

/// Value-only transforms used by startup recovery and provider sync. Persistence
/// and publication remain with ProviderConfigStore after the transform completes.
enum ProviderConfigReferenceTransforms {
    private struct EntryBucket {
        var representative: ModelEntry
        var newestEdit: ModelEntry?
        var uuids: [String]

        init(_ entry: ModelEntry) {
            representative = entry
            newestEdit = entry.userModifiedAt == nil ? nil : entry
            uuids = [entry.uuid]
        }

        mutating func append(_ entry: ModelEntry) {
            uuids.append(entry.uuid)
            let preferred = representative.isCustom != entry.isCustom
                ? !entry.isCustom : entry.uuid < representative.uuid
            if preferred { representative = entry }
            if let timestamp = entry.userModifiedAt,
               newestEdit == nil || newestEdit!.userModifiedAt! < timestamp {
                newestEdit = entry
            }
        }

        var survivor: ModelEntry {
            var result = representative
            if let edited = newestEdit, let timestamp = edited.userModifiedAt,
               (result.userModifiedAt ?? .distantPast) < timestamp {
                result.isHidden = edited.isHidden
                result.overrides = edited.overrides
                result.userModifiedAt = timestamp
            }
            return result
        }
    }

    static func deduplicate(_ input: ProviderConfig) -> (config: ProviderConfig, prunedEntryIds: [String]) {
        var positions: [String: Int] = [:]
        var buckets: [EntryBucket] = []
        for entry in input.modelEntries {
            if let position = positions[entry.compositeKey] { buckets[position].append(entry) }
            else {
                positions[entry.compositeKey] = buckets.count
                buckets.append(EntryBucket(entry))
            }
        }
        guard buckets.count != input.modelEntries.count else { return (input, []) }

        var output = input
        var aliases: [String: String] = [:]
        var pruned: [String] = []
        // Bucket order is the first occurrence of each model in the catalog.
        // Selection needs a linear scan, not a sorted array of complete models.
        output.modelEntries = buckets.map { bucket in
            let survivor = bucket.survivor
            for uuid in bucket.uuids where uuid != survivor.uuid {
                aliases[uuid] = survivor.uuid
                pruned.append(uuid)
            }
            return survivor
        }
        if !aliases.isEmpty { _ = rewriteGroupsAndPins(&output, aliases: aliases) }
        // Deduplication historically rewrites groups/pins only. Binding migration
        // is handled separately, keeping the original UUID for older builds.
        return (output, pruned)
    }

    /// Apply one alias step. Unknown references and explicit composite keys survive.
    /// Identity aliases report no change unless a persisted value actually changes.
    static func normalize(_ config: inout ProviderConfig, aliases: [String: String]) -> Bool {
        guard !aliases.isEmpty else { return false }
        var changed = rewriteGroupsAndPins(&config, aliases: aliases)
        func source(_ value: SessionModelSource) -> SessionModelSource {
            switch value {
            case .directEntry(let uuid, nil):
                guard let composite = aliases[uuid] else { return value }
                return .directEntry(modelEntryId: uuid, compositeKey: composite)
            case .directEntry: return value
            case .group(let group, let resolved):
                return .group(groupId: group, resolvedEntryId: aliases[resolved] ?? resolved)
            }
        }
        for (session, original) in config.sessionBindings {
            var binding = original
            binding.primarySource = source(original.primarySource)
            binding.subModelSource = original.subModelSource.map(source)
            if binding != original { config.sessionBindings[session] = binding; changed = true }
        }
        return changed
    }

    private static func orderedReferences(_ references: [String], aliases: [String: String]) -> [String] {
        var seen = Set<String>()
        return references.compactMap { reference in
            let destination = aliases[reference] ?? reference
            return seen.insert(destination).inserted ? destination : nil
        }
    }

    private static func rewriteGroupsAndPins(_ config: inout ProviderConfig, aliases: [String: String]) -> Bool {
        var changed = false
        for index in config.modelGroups.indices {
            let members = orderedReferences(config.modelGroups[index].memberEntryIds, aliases: aliases)
            if members != config.modelGroups[index].memberEntryIds {
                config.modelGroups[index].memberEntryIds = members
                changed = true
            }
            if let dates = rewrittenDates(config.modelGroups[index].addedMembers, aliases: aliases) {
                config.modelGroups[index].addedMembers = dates
                changed = true
            }
            if let dates = rewrittenDates(config.modelGroups[index].removedMembers, aliases: aliases) {
                config.modelGroups[index].removedMembers = dates
                changed = true
            }
        }
        let pins = orderedReferences(config.agentLoopModelEntryIds, aliases: aliases)
        if pins != config.agentLoopModelEntryIds { config.agentLoopModelEntryIds = pins; changed = true }
        return changed
    }

    /// Read every source from the original map. Removing sources before merging
    /// destinations prevents a later alias from deleting an earlier alias's result.
    private static func rewrittenDates(_ dates: [String: Date], aliases: [String: String]) -> [String: Date]? {
        let sources = dates.keys.filter { aliases[$0] != nil }
        guard !sources.isEmpty else { return nil }
        var result = dates
        for key in sources { result.removeValue(forKey: key) }
        for key in sources {
            let destination = aliases[key]!
            result[destination] = max(result[destination] ?? .distantPast, dates[key]!)
        }
        let unchanged = result.count == dates.count && dates.allSatisfy { key, date in
            guard let other = result[key] else { return false }
            // NaN is not equal to itself. An untouched payload must not dirty a
            // config merely because another reference was considered for rewriting.
            return date == other || date.timeIntervalSinceReferenceDate.bitPattern == other.timeIntervalSinceReferenceDate.bitPattern
        }
        return unchanged ? nil : result
    }
}
