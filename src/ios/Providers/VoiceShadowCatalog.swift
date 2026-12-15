import Foundation

/// A snapshot index for the Voice Services mirror. It never changes entries or
/// credentials, and evaluates owner-supplied visibility/availability in order.
struct VoiceShadowCatalog {
    struct Provider: Identifiable {
        let instanceId: String
        var id: String { instanceId }
        let displayName: String
        let inputModels: [ModelEntry]
        let outputModels: [ModelEntry]
    }
    private struct Entries {
        var inputs: [ModelEntry] = []
        var outputs: [ModelEntry] = []
        var latestModification: Date?
        var hasVoice: Bool { !inputs.isEmpty || !outputs.isEmpty }
    }
    private var entries: [String: Entries] = [:]

    init(entries source: [ModelEntry]) {
        for entry in source {
            let flags = entry.baseModel.capabilities.supportedModalities
            if flags.contains(.audioInput) { entries[entry.providerInstanceId, default: Entries()].inputs.append(entry) }
            if flags.contains(.audioOutput) { entries[entry.providerInstanceId, default: Entries()].outputs.append(entry) }
            if let date = entry.userModifiedAt {
                let previous = entries[entry.providerInstanceId]?.latestModification
                if previous == nil || date > previous! { entries[entry.providerInstanceId, default: Entries()].latestModification = date }
            }
        }
    }

    static func containsVoice(in entries: [ModelEntry], for instanceID: String) -> Bool {
        entries.contains { entry in
            entry.providerInstanceId == instanceID && !entry.baseModel.capabilities.supportedModalities.intersection([.audioInput, .audioOutput]).isEmpty
        }
    }

    static func normalizedKey(_ baseURL: String?) -> String {
        var value = (baseURL ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while value.last == "/" { value.removeLast() }
        if value.hasSuffix("/v1") { value.removeLast(3) }
        while value.last == "/" { value.removeLast() }
        return value
    }

    func providers(instances: [ProviderInstance], isDisabled: (String) -> Bool,
                   isAvailable: (ProviderInstance) -> Bool) -> [Provider] {
        var representatives: [String: ProviderInstance] = [:]
        for instance in instances {
            guard instance.isEnabled, entries[instance.id]?.hasVoice == true,
                  !isDisabled(instance.id), isAvailable(instance) else { continue }
            let base = Self.normalizedKey(instance.effectiveCustomBaseURL)
            let key = base.isEmpty ? "id:\(instance.id)" : base
            if let previous = representatives[key], !precedes(instance, previous) { continue }
            representatives[key] = instance
        }
        return representatives.values.map { instance in
            let group = entries[instance.id]!
            return Provider(instanceId: instance.id, displayName: instance.label,
                            inputModels: group.inputs, outputModels: group.outputs)
        }.sorted { ($0.displayName, $0.id) < ($1.displayName, $1.id) }
    }

    private func precedes(_ candidate: ProviderInstance, _ previous: ProviderInstance) -> Bool {
        let a = entries[candidate.id]?.latestModification ?? .distantPast
        let b = entries[previous.id]?.latestModification ?? .distantPast
        if a != b { return a > b }
        if candidate.createdAt != previous.createdAt { return candidate.createdAt < previous.createdAt }
        return candidate.id < previous.id
    }

    /// The duplicate hint includes hidden and unavailable shadows, as before.
    func hasDuplicates(instances: [ProviderInstance]) -> Bool {
        var seen = Set<String>()
        for instance in instances where instance.isEnabled && entries[instance.id]?.hasVoice == true {
            let key = Self.normalizedKey(instance.effectiveCustomBaseURL)
            if !key.isEmpty && !seen.insert(key).inserted { return true }
        }
        return false
    }
}
