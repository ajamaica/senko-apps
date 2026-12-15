import Foundation
import UIKit

extension ProviderConfigStore {
    func applyMergedConfigFromSync(_ newConfig: ProviderConfig) {
        apply(syncLifecycle.receive(newConfig, current: config, deferApply: deferSyncApply))
    }
    private var deferSyncApply: Bool {
        ProviderSyncApplyLifecycle.shouldDefer(isActive: UIApplication.shared.applicationState == .active,
            now: Date(), lastForeground: foreground, tracking: RunLoop.main.currentMode == .tracking)
    }
    private func apply(_ decision: ProviderSyncApplyLifecycle.Decision) {
        switch decision {
        case .unchanged: retryTimer?.invalidate(); retryTimer = nil
        case .deferred(let retry):
            guard let retry else { return }
            retryTimer?.invalidate()
            let timer = Timer(timeInterval: 0.3, repeats: false) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, let next = self.syncLifecycle.retry(retry, current: self.config, deferApply: self.deferSyncApply) else { return }
                    self.retryTimer = nil; self.apply(next)
                }
            }
            retryTimer = timer; RunLoop.main.add(timer, forMode: .default)
        case .apply(let plan):
            retryTimer?.invalidate(); retryTimer = nil
            publish(plan.config)
            persistence.writeInbound(plan.config) { error in AppLogger(category: "ProviderConfig").error("Could not write synced provider settings: \(error)") }
            previousSaved = plan.config
            if let db {
                persistence.enqueueDatabase {
                    await db.bulkReplace(from: plan.config, preserveLocalOnlyStateIfEmpty: true)
                    for id in plan.prunedEntryIDs {
                        await db.deleteEntryRow(id: id)
                        await ChatStore.shared.markDirty(recordType: "ProviderModelEntryV3", recordId: id, operation: "delete")
                    }
                }
            }
            for instance in plan.refreshInstances { Task { await refreshModels(for: instance) } }
        }
    }

    func thinkingRules(for instanceId: String) async -> [ThinkingRule] { await db?.loadThinkingRules(instanceId: instanceId) ?? [] }
    func reloadThinkingRuleCache() async {
        loading.invalidate()
        let fetch: ((String) async -> [ThinkingRule])? = db.map { database in { await database.loadThinkingRules(instanceId: $0) } }
        guard let read = await ruleLoading.read(instanceIDs: instances.map(\.id), load: fetch), ruleLoading.accept(read) else { return }
        ThinkingRuleCache.shared.replaceAll(read.rules)
    }
    @discardableResult func saveThinkingRule(_ rule: ThinkingRule, instanceId: String, sortOrder: Int) async -> Bool {
        await editRule(.save(rule, instanceID: instanceId, position: sortOrder))
    }
    @discardableResult func deleteThinkingRule(id: String, instanceId: String) async -> Bool { await editRule(.delete(id)) }
    @discardableResult func reorderThinkingRules(instanceId: String, orderedIds: [String]) async -> Bool { await editRule(.reorder(instanceID: instanceId, ids: orderedIds)) }
    private func editRule(_ edit: ProviderThinkingRulesLifecycle.Edit) async -> Bool {
        loading.invalidate()
        guard let db else { return false }
        let connection = ProviderThinkingRulesLifecycle.Database(
            load: { await db.loadThinkingRules(instanceId: $0) },
            save: { await db.upsertThinkingRule($0, instanceId: $1, sortOrder: $2) },
            delete: { await db.deleteThinkingRule(id: $0) },
            reorder: { await db.reorderThinkingRules(instanceId: $0, orderedIds: $1) })
        return await ruleLoading.perform(edit, database: connection, refresh: { await self.reloadThinkingRuleCache() },
            mark: { await ChatStore.shared.markDirty(recordType: "ProviderThinkingRuleV3", recordId: $0, operation: $1) })
    }

    typealias ShadowVoiceProvider = VoiceShadowCatalog.Provider
    func hasVoiceModels(for instanceId: String) -> Bool { VoiceShadowCatalog.containsVoice(in: config.modelEntries, for: instanceId) }
    func isVoiceShadowDisabled(_ instanceId: String) -> Bool { UserDefaults.standard.bool(forKey: "voiceShadowDisabled." + instanceId) }
    func setVoiceShadowDisabled(_ disabled: Bool, for instanceId: String) {
        UserDefaults.standard.set(disabled, forKey: "voiceShadowDisabled." + instanceId); objectWillChange.send()
    }
    func shadowVoiceProviders() -> [ShadowVoiceProvider] {
        VoiceShadowCatalog(entries: config.modelEntries).providers(instances: instances, isDisabled: isVoiceShadowDisabled,
            isAvailable: { VoiceProviderFactory.make(for: $0) != nil })
    }
    func hasFoldedShadowDuplicates() -> Bool { VoiceShadowCatalog(entries: config.modelEntries).hasDuplicates(instances: instances) }
    static func normalizedShadowKey(_ baseURL: String?) -> String { VoiceShadowCatalog.normalizedKey(baseURL) }

    typealias ModelFetchResult = ProviderModelLoader.FetchResult
    static func fetchModelsForInstance(_ instance: ProviderInstance, forceRefresh: Bool = false) async throws -> [LLMModel] {
        try await ProviderModelLoader.live.fetch(instance, forceRefresh: forceRefresh)
    }
    static func fetchModelsWithFallback(_ instance: ProviderInstance, forceRefresh: Bool = false) async throws -> ModelFetchResult {
        try await ProviderModelLoader.live.fetchWithFallback(instance, forceRefresh: forceRefresh)
    }
    func refreshModelsResult(for instance: ProviderInstance) async throws -> ModelFetchResult? { try await refresh(instance, reason: .manual) }
    func refreshModels(for instance: ProviderInstance) async { _ = try? await refreshModelsResult(for: instance) }
    private func refresh(_ instance: ProviderInstance, reason: ProviderModelRefreshLifecycle.Reason) async throws -> ModelFetchResult? {
        try await refreshLifecycle.refresh(instance, reason: reason,
            currentInstance: { self.instance(for: instance.id) },
            hasCustomModels: { self.config.modelEntries.contains { $0.providerInstanceId == instance.id && $0.isCustom } },
            fetch: { try await Self.fetchModelsWithFallback($0, forceRefresh: true) },
            apply: { self.replaceEntries(for: instance.id, models: $0, caller: $1) }, log: refreshLog)
    }
    private func refreshLog(_ level: ProviderModelRefreshLifecycle.LogLevel, _ message: String) {
        switch level { case .info: logger.info(message); case .warning: logger.warning(message); case .error: logger.error(message) }
    }
    func refreshAllModelsIfNeeded() {
        let selected = ProviderModelRefreshLifecycle.dailyInstances(instances, preferences: .standard, log: refreshLog)
        for instance in selected { Task { _ = try? await refresh(instance, reason: .daily) } }
    }
    func migrateVoiceModalityIfNeeded() {
        let selected = ProviderModelRefreshLifecycle.migrationInstances(instances, preferences: .standard,
            isThirdParty: ProviderModelLoader.isThirdParty, log: refreshLog)
        for instance in selected { Task { await refreshModels(for: instance) } }
    }
}

enum ModelRefreshError: Error, LocalizedError {
    case noCredential
    case modelsDevNoMatch(warnings: [String])
    var errorDescription: String? {
        switch self {
        case .noCredential: "Add a credential before refreshing the model list."
        case .modelsDevNoMatch(let warnings): (["No matching models were found."] + warnings).joined(separator: "\n")
        }
    }
}
