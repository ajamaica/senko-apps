import Foundation

/// Builds a complete group-and-selection value before the owner publishes it.
/// A nil update means reuse without saving; valid explicit choices still save
/// even when they select the current ID, matching the existing setter contract.
enum ProviderGroupDefaults {
    struct Result {
        let groupID: String
        let updated: ProviderConfig?
        let message: String?
    }
    enum VoiceDirection {
        case input, output
        var selection: WritableKeyPath<ProviderConfig, String?> {
            self == .input ? \.voiceInputGroupId : \.voiceOutputGroupId
        }
    }

    static func choosing(
        _ entry: ModelEntry, in config: ProviderConfig,
        providerEnabled: Bool, managedInstanceID: String
    ) -> Result? {
        guard providerEnabled, !entry.isHidden else { return nil }
        let managedDefault = config.modelGroups.first(where: { $0.id == "senko-managed-default" })
        let useManagedDefault = entry.providerInstanceId == managedInstanceID &&
            (managedDefault == nil || managedDefault?.memberEntryIds.first == entry.id)
        let id = useManagedDefault ? "senko-managed-default" : "senko-choice-" + entry.id
        let group = useManagedDefault || config.modelGroups.contains(where: { $0.id == id }) ? nil
            : ModelGroup(id: id, name: entry.model.displayName, memberEntryIds: [entry.id])
        return selecting(id, group: group, at: \.defaultPrimaryGroupId, in: config)
    }

    static func voice(
        _ direction: VoiceDirection, in config: ProviderConfig, systemProviderID: String,
        name: () -> String, makeID: () -> String = { UUID().uuidString }
    ) -> Result {
        if let id = config[keyPath: direction.selection], config.modelGroups.contains(where: { $0.id == id }) {
            return Result(groupID: id, updated: nil, message: nil)
        }
        let input = direction == .input
        let models = input ? ["system-asr-online", "system-asr-offline"] : ["system-tts"]
        let group = ModelGroup(id: makeID(), name: name(), memberEntryIds: models.map { systemProviderID + "/" + $0 })
        let kind = input ? "Input" : "Output"
        let members = input ? "System ASR online+offline" : "System Voice (Auto)"
        return selecting(group.id, group: group, at: direction.selection, in: config,
            message: "[Voice] auto-created default Voice \(kind) group \(group.id.prefix(8)) [\(members)]")
    }

    static func needsStartupGroup(_ config: ProviderConfig) -> Bool {
        !config.instances.isEmpty && config.modelGroups.isEmpty
    }

    static func startup(
        in config: ProviderConfig, mostUsedModelID: String?, makeID: () -> String = { UUID().uuidString }
    ) -> Result? {
        guard needsStartupGroup(config) else { return nil }
        // An unavailable historical model intentionally does not select another
        // model. Only absent history falls back to the first visible entry.
        guard let entry = config.modelEntries.first(where: {
            !$0.isHidden && (mostUsedModelID == nil || $0.baseModel.id == mostUsedModelID)
        }) else { return nil }
        let group = ModelGroup(id: makeID(), name: "Default Models", memberEntryIds: [entry.id])
        return selecting(group.id, group: group, at: \.defaultPrimaryGroupId, in: config,
            message: "Created default model group with \(entry.model.displayName)")
    }

    private static func selecting(
        _ id: String, group: ModelGroup?, at selection: WritableKeyPath<ProviderConfig, String?>,
        in config: ProviderConfig, message: String? = nil
    ) -> Result {
        var updated = config
        if let group { updated.modelGroups.append(group) }
        updated[keyPath: selection] = id
        return Result(groupID: id, updated: updated, message: message)
    }
}
