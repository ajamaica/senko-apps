import Foundation

extension ProviderConfigStore {
    func installManagedConfiguration(_ bootstrap: SenkoBootstrap) {
        UserDefaults.standard.set(bootstrap.limits.maxOutputTokens, forKey: SenkoManaged.outputLimitKey)
        let id = SenkoManaged.instanceID
        if !instances.contains(where: { $0.id == id }) {
            var next = config
            next.instances.append(ProviderInstance(id: id, label: "Senko", providerType: .openAI, credentialType: .apiKey))
            publish(next)
        }
        var models = bootstrap.models.map {
            LLMModel(id: $0.id, displayName: $0.name, provider: "openai",
                modalityOverride: bootstrap.capabilities.vision == true ? [.textInput, .imageInput, .textOutput] : .textOnly,
                contextWindow: $0.contextWindow, maxOutputTokens: $0.maxOutputTokens, supportsReasoning: false)
        }
        if let image = bootstrap.media?.image { models.append(LLMModel(id: image.id, displayName: image.name, provider: "openai", modalityOverride: [.textInput, .imageInput, .imageOutput])) }
        if let voice = bootstrap.media?.voice { models.append(LLMModel(id: voice.id, displayName: voice.name, provider: "openai", modalityOverride: .audioOutput)) }
        replaceEntries(for: id, models: models)
        var next = config
        func upsert(_ group: ModelGroup) {
            if let position = next.modelGroups.firstIndex(where: { $0.id == group.id }) { next.modelGroups[position] = group }
            else { next.modelGroups.append(group) }
        }
        let primary = "senko-managed-default"
        if let position = next.modelGroups.firstIndex(where: { $0.id == primary }) {
            next.modelGroups[position].memberEntryIds = [id + "/" + bootstrap.defaultModel]
        } else {
            upsert(ModelGroup(id: primary, name: "Senko", memberEntryIds: [id + "/" + bootstrap.defaultModel]))
        }
        if next.defaultPrimaryGroupId == nil { next.defaultPrimaryGroupId = primary }
        for (role, model) in [("images", bootstrap.media?.image), ("voice", bootstrap.media?.voice)] {
            let groupID = "senko-managed-" + role
            if let model { upsert(ModelGroup(id: groupID, name: model.name, memberEntryIds: [id + "/" + model.id])) }
            else {
                next.modelGroups.removeAll { $0.id == groupID }
                next.agentLoopGroupIds.removeAll { $0 == groupID }
                if next.voiceOutputGroupId == groupID { next.voiceOutputGroupId = nil }
            }
        }
        commit(next)
    }
}
