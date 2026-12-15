import Foundation

/// Reconciles one provider's fetched catalog before the store publishes or saves it.
/// Inference and identity creation are supplied by the owner; this layer owns the
/// entry-selection, retention, ordering, and reference-pruning policies.
enum ProviderCatalogRefresh {
    struct Result {
        var config: ProviderConfig
        let previousModelIds: [String]
        let fetchedModelIds: [String]
        let customModelIds: [String]
        let voiceModelIds: [String]
        let prunedEntryIds: Set<String>
        let suspiciousShrink: Bool
        let affectedGroupNames: [String]
    }

    static func reconcile(
        _ input: ProviderConfig,
        instanceId: String,
        models: [LLMModel],
        templateModels: [LLMModel],
        infer: (LLMModel) -> LLMModel,
        makeUUID: () -> String = { UUID().uuidString }
    ) -> Result {
        var output = input
        var existing: [ModelEntry] = []
        var selected: [String: ModelEntry] = [:]
        output.modelEntries = input.modelEntries.filter { entry in
            guard entry.providerInstanceId == instanceId else { return true }
            existing.append(entry)
            // Refresh uses the last entry at equal custom status, while always
            // preferring non-custom. This differs from startup deduplication.
            if selected[entry.baseModel.id]?.isCustom != false || !entry.isCustom {
                selected[entry.baseModel.id] = entry
            }
            return false
        }

        var voiceModalities: [String: ModelModality] = [:]
        for model in templateModels {
            if let modality = model.modalityOverride,
               !modality.intersection([.audioInput, .audioOutput]).isEmpty {
                voiceModalities[model.id] = modality
            }
        }
        func refreshedEntry(_ model: LLMModel, prior: ModelEntry?, custom: Bool) -> ModelEntry {
            ModelEntry(uuid: prior?.uuid ?? makeUUID(), providerInstanceId: instanceId,
                model: model, overrides: prior?.overrides ?? ModelOverrides(), isCustom: custom,
                isHidden: prior?.isHidden ?? false, userModifiedAt: prior?.userModifiedAt)
        }

        var fetched = Set<String>()
        var fetchedIds: [String] = []
        for model in models where fetched.insert(model.id).inserted {
            fetchedIds.append(model.id)
            var resolved = infer(model)
            if let modality = voiceModalities[model.id] { resolved.modalityOverride = modality }
            output.modelEntries.append(refreshedEntry(resolved, prior: selected[model.id], custom: false))
        }

        var customIds: [String] = []
        var voiceEntries: [ModelEntry] = []
        for entry in existing where !fetched.contains(entry.baseModel.id) {
            if entry.isCustom {
                output.modelEntries.append(refreshedEntry(infer(entry.baseModel), prior: entry, custom: true))
                customIds.append(entry.baseModel.id)
            } else if voiceModalities[entry.baseModel.id] != nil {
                // Membership in the audio template is authoritative even if an
                // earlier API refresh corrupted the seed's stored modality.
                voiceEntries.append(entry)
            }
        }
        output.modelEntries.append(contentsOf: voiceEntries)

        let surviving = Set(output.modelEntries.map(\.id))
        let pruned = Set(existing.map(\.id)).subtracting(surviving)
        let suspicious = existing.count >= 4 && fetched.count * 2 < existing.count
        var affectedGroups: [String] = []
        if !pruned.isEmpty && !suspicious {
            for index in output.modelGroups.indices {
                let members = output.modelGroups[index].memberEntryIds
                let retained = members.filter { !pruned.contains($0) }
                if members.count != retained.count {
                    output.modelGroups[index].memberEntryIds = retained
                    affectedGroups.append(output.modelGroups[index].name)
                }
            }
            output.agentLoopModelEntryIds.removeAll { pruned.contains($0) }
        }
        // A suspicious API shrink still removes unavailable model entries, but
        // keeps their group/pin references visible for recovery or user removal.
        // Refresh does not alter member timestamps, bindings, or tombstones.
        return Result(config: output, previousModelIds: existing.map(\.baseModel.id),
            fetchedModelIds: fetchedIds, customModelIds: customIds,
            voiceModelIds: voiceEntries.map(\.baseModel.id), prunedEntryIds: pruned,
            suspiciousShrink: suspicious, affectedGroupNames: affectedGroups)
    }
}
