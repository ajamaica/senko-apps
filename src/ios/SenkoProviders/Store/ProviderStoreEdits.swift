import Foundation

extension ProviderConfigStore {
    var instances: [ProviderInstance] { config.instances }
    var modelEntries: [ModelEntry] { index.modelEntries }
    var modelGroups: [ModelGroup] { config.modelGroups }
    func instance(for id: String) -> ProviderInstance? {
        (id == SystemVoiceProvider.builtinProviderId || id.hasPrefix(SystemVoiceProvider.builtinProviderId + "/")) ? SystemVoiceProvider.providerInstance : index.instances[id]
    }
    func entry(for entryId: String) -> ModelEntry? {
        SystemVoiceCatalog.entry(forCompositeId: entryId) ?? index.references.resolve(entryId, aliases: legacyUuidToCompositeKey)
    }
    func entries(for instanceId: String) -> [ModelEntry] { ModelReleaseIndex.sorted(index.entriesByProvider[instanceId] ?? []) }
    func visibleEntries(for instanceId: String) -> [ModelEntry] { entries(for: instanceId).filter { !$0.isHidden } }
    func group(for id: String) -> ModelGroup? { index.groups[id] }
    func normalizeEntryRef(_ ref: String) -> String { entry(for: ref)?.compositeKey ?? ref }

    func addInstance(_ instance: ProviderInstance) {
        let plan = ProviderInstanceEdits.adding(instance, to: config, appleModels: { AppleAI.models },
            oauthModels: { type in ModelsDevAPI.enrichModels(type == .openAI ? LLMModel.allOpenAICodexOAuth : type.builtInModels) },
            hasManualToken: { ProviderKeychainHelper.loadOAuthString(instanceId: instance.id, account: "manual-oauth-token") != nil },
            voiceEntries: { VoiceProviderTemplate.mockEntries(for: instance) })
        commit(plan.config)
        if plan.refresh { Task { await refreshModels(for: instance) } }
    }
    func updateInstance(_ instance: ProviderInstance) {
        if let updated = ProviderInstanceEdits.replacing(instance, in: config) { commit(updated) }
    }
    func setImageEndpointResolved(instanceId: String, endpoint: ImageEndpointMode) {
        if let updated = ProviderInstanceEdits.resolvingImageEndpoint(endpoint, for: instanceId, in: config) { commit(updated) }
    }
    func reorderInstances(_ newOrder: [String]) { commit(ProviderInstanceEdits.reordering(newOrder, in: config)) }
    func removeInstance(_ instanceId: String) {
        let plan = ProviderInstanceEdits.removing(instanceId, from: config, aliases: legacyUuidToCompositeKey)
        publish(plan.config)
        ProviderKeychainHelper.deleteAPIKey(instanceId: instanceId)
        for account in ["oauth-token", "oauth-email", "oauth-gcp-project", "manual-oauth-token"] {
            ProviderKeychainHelper.deleteOAuthString(instanceId: instanceId, account: account)
        }
        save()
        markDeleted("ProviderInstanceV3", ids: [instanceId])
        markDeleted("ProviderModelEntryV3", ids: plan.entryIDs)
        markDeleted("ProviderModelGroupV3", ids: plan.groupIDs)
    }
    @discardableResult func addEntry(_ entry: ModelEntry) -> Bool {
        guard let updated = ProviderEntryEdits.adding(entry, to: config, infer: { $0.withInferredModality() }) else { return false }
        commit(updated); return true
    }
    func updateEntry(_ entry: ModelEntry) {
        if let updated = ProviderEntryEdits.updating(entry, in: config) { commit(updated) }
    }
    func removeEntry(_ entryId: String) {
        let plan = ProviderEntryEdits.removing(entryId, from: config, aliases: legacyUuidToCompositeKey)
        commit(plan.config); markDeleted("ProviderModelEntryV3", ids: plan.recordIDs)
    }
    func replaceEntries(for instanceId: String, models rawModels: [LLMModel], caller: String = #function) {
        let template = instance(for: instanceId).flatMap { VoiceProviderTemplate.template(forBaseURL: $0.effectiveCustomBaseURL) }
        let plan = ProviderCatalogRefresh.reconcile(config, instanceId: instanceId, models: rawModels,
            templateModels: template?.mockModels ?? [], infer: { $0.withInferredModality() })
        commit(plan.config)
    }
    func ensureVoiceTemplateModels() {
        let templates = instances.compactMap { instance -> ProviderVoiceTemplateCatalog.Template? in
            guard let template = VoiceProviderTemplate.template(forBaseURL: instance.effectiveCustomBaseURL) else { return nil }
            return .init(id: instance.id, label: instance.label, mockModels: template.mockModels)
        }
        let plan = ProviderVoiceTemplateCatalog.reconcile(config, templates: templates)
        if plan.changed { commit(plan.config) }
    }

    func addGroup(_ group: ModelGroup) { editGroup(.append(group)) }
    func updateGroup(_ group: ModelGroup) { editGroup(.replace(group)) }
    func reorderGroups(_ newOrder: [String]) { editGroup(.reorder(newOrder)) }
    func removeGroup(_ groupId: String) { editGroup(.remove(groupId)); markDeleted("ProviderModelGroupV3", ids: [groupId]) }
    private func editGroup(_ edit: ProviderGroupEdits.Edit) {
        if let updated = ProviderGroupEdits.applying(edit, to: config) { commit(updated) }
    }
    func useAsDefault(_ entry: ModelEntry) {
        if let plan = ProviderGroupDefaults.choosing(entry, in: config,
            providerEnabled: instance(for: entry.providerInstanceId)?.isEnabled == true, managedInstanceID: SenkoManaged.instanceID), let updated = plan.updated { commit(updated) }
    }
    @discardableResult func ensureDefaultVoiceInputGroup() -> String? { voiceGroup(.input) }
    @discardableResult func ensureDefaultVoiceOutputGroup() -> String? { voiceGroup(.output) }
    private func voiceGroup(_ direction: ProviderGroupDefaults.VoiceDirection) -> String {
        let plan = ProviderGroupDefaults.voice(direction, in: config, systemProviderID: SystemVoiceProvider.builtinProviderId,
            name: { direction == .input ? AppLocalized("Voice Input") : AppLocalized("Voice Output") })
        if let updated = plan.updated { commit(updated) }
        return plan.groupID
    }
    func createDefaultGroupIfNeeded() async {
        guard ProviderGroupDefaults.needsStartupGroup(config) else { return }
        let selection = defaultPrimaryGroupId
        let model = await ChatStore.shared.fetchMostUsedModelId(since: Date().addingTimeInterval(-7 * 86_400))
        guard !Task.isCancelled, defaultPrimaryGroupId == selection,
              let plan = ProviderGroupDefaults.startup(in: config, mostUsedModelID: model), let updated = plan.updated else { return }
        commit(updated)
    }

    private func edit(_ mutation: (inout ProviderConfig) -> Void) { var value = config; mutation(&value); commit(value) }
    var defaultPrimaryGroupId: String? { get { config.defaultPrimaryGroupId } set { edit { $0.defaultPrimaryGroupId = newValue } } }
    var defaultSubGroupId: String? { get { config.defaultSubGroupId } set { edit { $0.defaultSubGroupId = newValue } } }
    var voiceInputGroupId: String? { get { config.voiceInputGroupId } set { edit { $0.voiceInputGroupId = newValue } } }
    var voiceOutputGroupId: String? { get { config.voiceOutputGroupId } set { edit { $0.voiceOutputGroupId = newValue } } }
    var visionGroupId: String? { get { config.visionGroupId } set { edit { $0.visionGroupId = newValue } } }
    var agentLoopModelEntryIds: [String] { get { config.agentLoopModelEntryIds } set { edit { $0.agentLoopModelEntryIds = newValue } } }
    var agentLoopGroupIds: [String] { get { config.agentLoopGroupIds } set { edit { $0.agentLoopGroupIds = newValue } } }
    func addAgentLoopEntry(_ entryId: String) { if !agentLoopModelEntryIds.contains(entryId) { agentLoopModelEntryIds.append(entryId) } }
    func removeAgentLoopEntry(_ entryId: String) { agentLoopModelEntryIds.removeAll { $0 == entryId } }
    func addAgentLoopGroup(_ groupId: String) { if !agentLoopGroupIds.contains(groupId) { agentLoopGroupIds.append(groupId) } }
    func removeAgentLoopGroup(_ groupId: String) { agentLoopGroupIds.removeAll { $0 == groupId } }
    func binding(for sessionId: String) -> SessionModelBinding? { config.sessionBindings[sessionId] }
    func setBinding(_ binding: SessionModelBinding, for sessionId: String) { edit { $0.sessionBindings[sessionId] = binding } }
    func removeBinding(for sessionId: String) { edit { $0.sessionBindings[sessionId] = nil } }
    func inferenceConfig(for sessionId: String) -> SessionInferenceConfig? { config.sessionInferenceConfigs[sessionId] }
    func setInferenceConfig(_ cfg: SessionInferenceConfig, for sessionId: String) { edit { $0.sessionInferenceConfigs[sessionId] = cfg } }
    func removeInferenceConfig(for sessionId: String) { edit { $0.sessionInferenceConfigs[sessionId] = nil } }

    var resolvedAgentLoopEntries: [ModelEntry] {
        let refs = agentLoopModelEntryIds + agentLoopGroupIds.flatMap { group(for: $0)?.memberEntryIds ?? [] }
        var seen = Set<String>()
        return refs.compactMap { entry(for: $0) }.filter { seen.insert($0.id).inserted }
    }
    func usesSenko(sessionId: String? = nil) -> Bool {
        let ref: String?
        if let sessionId { ref = binding(for: sessionId)?.primarySource.preferredReference }
        else if let groupId = defaultPrimaryGroupId, let group = group(for: groupId) { ref = ModelGroupRouter.resolve(group: group, sessionId: "", store: self) }
        else { ref = nil }
        guard let ref, let entry = entry(for: ref), entry.providerInstanceId == SenkoManaged.instanceID else { return false }
        return instance(for: entry.providerInstanceId)?.isEnabled == true
    }
    func agentLoopEntries(sessionId: String?) -> [ModelEntry] {
        var entries = resolvedAgentLoopEntries.filter { $0.providerInstanceId != SenkoManaged.instanceID }
        if usesSenko(sessionId: sessionId) {
            entries.removeAll { $0.model.capabilities.supportedModalities.contains(.imageOutput) }
            entries += config.modelEntries.filter { $0.providerInstanceId == SenkoManaged.instanceID && $0.baseModel.id != "senko-voice" }
        }
        return entries
    }
    func learnLegacyUuids(_ pairs: [String: String]) {
        guard let plan = ProviderAliasLearning(pairs: pairs, aliases: legacyUuidToCompositeKey, config: config) else { return }
        loading.invalidate()
        legacyUuidToCompositeKey = plan.aliases
        if let db { let json = plan.persistedJSON; persistence.enqueueDatabase { await db.setLegacyUuidMapKV(json) } }
        if let updated = plan.normalizedConfig { commit(updated) }
    }
    func canonicalEntryId(forLegacy id: String) -> String? { id.contains("/") ? nil : legacyUuidToCompositeKey[id] }
    @discardableResult func normalizeReferences() -> Bool {
        var value = config
        guard ProviderConfigReferenceTransforms.normalize(&value, aliases: legacyUuidToCompositeKey) else { return false }
        publish(value); return true
    }
    static func dedupeEntriesByModel(_ input: ProviderConfig) -> (config: ProviderConfig, prunedEntryIds: [String]) { ProviderConfigReferenceTransforms.deduplicate(input) }
}
