import Foundation

/// Reconciles template seeds without repeatedly scanning every provider's models.
/// Entries keep their original positions; additions append in template order.
enum ProviderVoiceTemplateCatalog {
    struct Template {
        let id: String
        let label: String
        let mockModels: [LLMModel]
    }

    struct Change {
        let label: String
        let removedModelIds: [String]
        let addedModelIds: [String]
        let healedModelIds: [String]
    }

    struct Result {
        let config: ProviderConfig
        let changes: [Change]
        var changed: Bool { !changes.isEmpty }
    }

    static func reconcile(_ input: ProviderConfig, templates: [Template],
                          makeUUID: () -> String = { UUID().uuidString }) -> Result {
        guard !templates.isEmpty else { return Result(config: input, changes: []) }
        var slots = input.modelEntries.map(Optional.some)
        var positions: [String: [Int]] = [:]
        for (index, entry) in input.modelEntries.enumerated() {
            positions[entry.providerInstanceId, default: []].append(index)
        }
        var changes: [Change] = []
        // Keep plans ordered: duplicate instance IDs can have different templates.
        // Later plans must see both removals and additions from earlier plans.
        for template in templates {
            var modelsById: [String: LLMModel] = [:]
            for model in template.mockModels where modelsById[model.id] == nil { modelsById[model.id] = model }
            var existingIds = Set<String>(), removed = Set<String>()
            var added: [String] = [], healed: [String] = []
            func healing(_ entry: ModelEntry) -> ModelEntry {
                guard let model = modelsById[entry.baseModel.id],
                      model.modalityOverride != entry.baseModel.modalityOverride else { return entry }
                healed.append(model.id)
                // Modality mismatch replaces the whole template base model, while
                // keeping the user's overlay and identity. Equal modality is a no-op.
                return ModelEntry(uuid: entry.uuid, providerInstanceId: entry.providerInstanceId,
                    model: model, overrides: entry.overrides, isCustom: entry.isCustom,
                    isHidden: entry.isHidden, userModifiedAt: entry.userModifiedAt)
            }
            for index in positions[template.id] ?? [] {
                guard let entry = slots[index] else { continue }
                let id = entry.baseModel.id
                existingIds.insert(id)
                let shape = entry.baseModel.modalityOverride
                if modelsById[id] == nil && (shape == .audioInput || shape == .audioOutput) {
                    // Remove the exact seed entry, not every entry with its model
                    // ID. API models sharing that ID can have non-seed modalities.
                    slots[index] = nil
                    removed.insert(id)
                } else {
                    slots[index] = healing(entry)
                }
            }
            for model in template.mockModels where !existingIds.contains(model.id) {
                let entry = ModelEntry(uuid: makeUUID(), providerInstanceId: template.id, model: model)
                positions[template.id, default: []].append(slots.count)
                slots.append(healing(entry))
                added.append(model.id)
                // Do not extend existingIds here: the original template's duplicate
                // rows are appended together, then healed against its first row.
            }
            if !removed.isEmpty || !added.isEmpty || !healed.isEmpty {
                changes.append(Change(label: template.label, removedModelIds: removed.sorted(),
                    addedModelIds: added, healedModelIds: healed))
            }
        }
        guard !changes.isEmpty else { return Result(config: input, changes: []) }
        var output = input
        output.modelEntries = slots.compactMap { $0 }
        return Result(config: output, changes: changes)
    }
}
