import Foundation

// Reconstructed from the frozen public/native contracts.
struct ProviderConfigTombstone: Codable, Hashable {
    let id: String
    let deletedAt: Date
}

struct ProviderConfig: Codable, Equatable {
    var instances: [ProviderInstance]
    var modelEntries: [ModelEntry]
    var modelGroups: [ModelGroup]
    var defaultPrimaryGroupId: String?
    var defaultSubGroupId: String?
    var sessionBindings: [String: SessionModelBinding]
    var agentLoopModelEntryIds: [String]
    var agentLoopGroupIds: [String]
    var voiceInputGroupId: String?
    var voiceOutputGroupId: String?
    var visionGroupId: String?
    var sessionInferenceConfigs: [String: SessionInferenceConfig]
    var deletedInstances: [ProviderConfigTombstone]
    var deletedModelEntries: [ProviderConfigTombstone]
    var deletedModelGroups: [ProviderConfigTombstone]

    static let empty = ProviderConfig(
        instances: [], modelEntries: [], modelGroups: [],
        defaultPrimaryGroupId: nil, defaultSubGroupId: nil, sessionBindings: [:]
    )

    init(instances: [ProviderInstance], modelEntries: [ModelEntry], modelGroups: [ModelGroup], defaultPrimaryGroupId: String?,
         defaultSubGroupId: String?, sessionBindings: [String: SessionModelBinding], agentLoopModelEntryIds: [String] = [],
         agentLoopGroupIds: [String] = [], voiceInputGroupId: String? = nil, voiceOutputGroupId: String? = nil,
         visionGroupId: String? = nil, sessionInferenceConfigs: [String: SessionInferenceConfig] = [:],
         deletedInstances: [ProviderConfigTombstone] = [], deletedModelEntries: [ProviderConfigTombstone] = [],
         deletedModelGroups: [ProviderConfigTombstone] = []) {
        (self.instances, self.modelEntries, self.modelGroups) = (instances, modelEntries, modelGroups)
        (self.defaultPrimaryGroupId, self.defaultSubGroupId) = (defaultPrimaryGroupId, defaultSubGroupId)
        (self.sessionBindings, self.sessionInferenceConfigs) = (sessionBindings, sessionInferenceConfigs)
        (self.agentLoopModelEntryIds, self.agentLoopGroupIds) = (agentLoopModelEntryIds, agentLoopGroupIds)
        (self.voiceInputGroupId, self.voiceOutputGroupId, self.visionGroupId) = (voiceInputGroupId, voiceOutputGroupId, visionGroupId)
        (self.deletedInstances, self.deletedModelEntries, self.deletedModelGroups) = (deletedInstances, deletedModelEntries, deletedModelGroups)
    }

    init(from decoder: Decoder) throws {
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        // Preserve the observed first error when several saved fields are bad.
        let connections = try saved.decode([ProviderInstance].self, forKey: .instances)
        let entries = try saved.decode([ModelEntry].self, forKey: .modelEntries)
        let bindings = try saved.decode([String: SessionModelBinding].self, forKey: .sessionBindings)
        let primary = try saved.decodeIfPresent(String.self, forKey: .defaultPrimaryGroupId)
        let secondary = try saved.decodeIfPresent(String.self, forKey: .defaultSubGroupId)
        let input = try saved.decodeIfPresent(String.self, forKey: .voiceInputGroupId)
        let output = try saved.decodeIfPresent(String.self, forKey: .voiceOutputGroupId)
        let vision = try saved.decodeIfPresent(String.self, forKey: .visionGroupId)
        let loopEntries = try saved.decodeIfPresent([String].self, forKey: .agentLoopModelEntryIds) ?? []
        let loopGroups = try saved.decodeIfPresent([String].self, forKey: .agentLoopGroupIds) ?? []
        let inference = try saved.decodeIfPresent([String: SessionInferenceConfig].self, forKey: .sessionInferenceConfigs) ?? [:]
        let removedConnections = try saved.decodeIfPresent([ProviderConfigTombstone].self, forKey: .deletedInstances) ?? []
        let removedEntries = try saved.decodeIfPresent([ProviderConfigTombstone].self, forKey: .deletedModelEntries) ?? []
        let removedGroups = try saved.decodeIfPresent([ProviderConfigTombstone].self, forKey: .deletedModelGroups) ?? []
        let groupRows = (try? saved.decode([RecoverableGroup].self, forKey: .modelGroups)) ?? []
        self.init(
            instances: connections, modelEntries: entries, modelGroups: groupRows.compactMap(\.value),
            defaultPrimaryGroupId: primary, defaultSubGroupId: secondary, sessionBindings: bindings,
            agentLoopModelEntryIds: loopEntries, agentLoopGroupIds: loopGroups,
            voiceInputGroupId: input, voiceOutputGroupId: output, visionGroupId: vision,
            sessionInferenceConfigs: inference, deletedInstances: removedConnections,
            deletedModelEntries: removedEntries, deletedModelGroups: removedGroups
        )
    }

    // Decode each array slot independently so one invalid group cannot discard
    // a valid neighbor. A wrong outer container is handled by the caller.
    private struct RecoverableGroup: Decodable {
        let value: ModelGroup?
        init(from decoder: Decoder) throws {
            value = try? ModelGroup(from: decoder)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case instances, modelEntries, modelGroups
        case sessionBindings, sessionInferenceConfigs
        case defaultPrimaryGroupId, defaultSubGroupId
        case voiceInputGroupId, voiceOutputGroupId, visionGroupId
        case agentLoopModelEntryIds, agentLoopGroupIds
        case deletedInstances, deletedModelEntries, deletedModelGroups
    }
}
