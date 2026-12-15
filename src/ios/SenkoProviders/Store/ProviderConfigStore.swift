import Foundation
import Combine
import CoreFoundation
import UIKit

@MainActor
final class ProviderConfigStore: ObservableObject {
    static let shared = ProviderConfigStore()
    @Published private(set) var config: ProviderConfig {
        didSet {
            cachedIndex = nil
            loading.invalidate()
            if oldValue.instances.map(\.id) != config.instances.map(\.id) { ruleLoading.invalidate() }
            refreshLifecycle.reconcileInstances(config.instances)
        }
    }
    @Published var authRevision: UInt = 0
    private(set) var configRevision: UInt = 0
    private(set) var db: ProviderConfigDB? { didSet { loading.invalidate(); ruleLoading.invalidate() } }
    var legacyUuidToCompositeKey: [String: String] = [:]
    let persistence: ProviderConfigPersistence
    let loading = ProviderConfigLoadLifecycle()
    let ruleLoading = ProviderThinkingRulesLifecycle()
    let refreshLifecycle = ProviderModelRefreshLifecycle(managedInstanceID: SenkoManaged.instanceID)
    let syncLifecycle = ProviderSyncApplyLifecycle()
    let fileURL: URL
    let logger = AppLogger(category: "ProviderConfig")
    var previousSaved: ProviderConfig?
    var degradation: ProviderConfigJSONLoader.Degradation
    var foreground = Date.distantPast
    var retryTimer: Timer?
    var observations: [NSObjectProtocol] = []
    private var recoveryObservation: NSObjectProtocol?
    private var cachedIndex: ProviderCatalogIndex?
    var index: ProviderCatalogIndex {
        if let cachedIndex { return cachedIndex }
        let value = ProviderCatalogIndex(config); cachedIndex = value; return value
    }

    // Darwin notifications have no payload. Re-probe both credential caches
    // and refresh the UI when iCloud changes the underlying Keychain view.
    private static let keychainObservation: Void = {
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), nil, { _, _, _, _, _ in
            ProviderCredentialCache.shared.invalidateAll()
            Task { @MainActor in
                ProviderRowCredentialCache.shared.invalidateAll()
                ProviderConfigStore.shared.credentialsDidChange()
            }
        }, "com.apple.security.view-change" as CFString, nil, .deliverImmediately)
    }()

    nonisolated static var configFileURLForBackup: URL {
        let directory = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("SenkoChat", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("provider-config.json")
    }
    convenience init() { self.init(fileURL: Self.configFileURLForBackup, live: true) }
    convenience init(fileURL: URL) { self.init(fileURL: fileURL, live: false) }
    convenience init(fileURL: URL, database: ProviderConfigDB) {
        self.init(fileURL: fileURL)
        db = database
    }
    private init(fileURL: URL, live: Bool) {
        self.fileURL = fileURL
        persistence = ProviderConfigPersistence(url: fileURL)
        let seed = ProviderConfigJSONLoader.read(from: fileURL, builtinID: SystemVoiceProvider.builtinProviderId)
        config = seed.config; previousSaved = seed.config; degradation = seed.degradation
        guard live else { return }
        _ = Self.keychainObservation
        observations.append(NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.foreground = Date(); self?.recoverProtectedData() }
        })
        if degradation != .none {
            recoveryObservation = NotificationCenter.default.addObserver(forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.recoverProtectedData() }
            }
        }
        if degradation == .none { ensureVoiceTemplateModels() }
        openDatabase()
    }
    deinit {
        for observer in observations { NotificationCenter.default.removeObserver(observer) }
        if let recoveryObservation { NotificationCenter.default.removeObserver(recoveryObservation) }
        retryTimer?.invalidate()
    }
    func credentialsDidChange() { authRevision &+= 1 }
    func publish(_ value: ProviderConfig) { config = value }
    func commit(_ value: ProviderConfig) { publish(value); save() }
    func applyConfig(_ newConfig: ProviderConfig) { commit(newConfig) }

    func save() {
        guard degradation == .none else {
            logger.warning("Provider settings were not saved because the existing file could not be loaded safely")
            return
        }
        configRevision &+= 1
        do { try persistence.writeLocal(config) } catch { logger.error("Could not save provider settings: \(error)") }
        let snapshot = config, prior = previousSaved
        previousSaved = snapshot
        if let db {
            persistence.enqueueDatabase {
                await db.bulkReplace(from: snapshot)
                for record in ProviderSyncDirtyPlan(prior: prior, current: snapshot).upserts {
                    await ChatStore.shared.markDirty(recordType: record.kind.rawValue, recordId: record.id, operation: "upsert")
                }
            }
        }
        Task { await ChatStore.shared.markDirty(recordType: "ProviderConfig", recordId: "provider-config") }
    }
    func markDeleted(_ kind: String, ids: some Sequence<String>) {
        let ids = Array(ids)
        Task { for id in ids { await ChatStore.shared.markDirty(recordType: kind, recordId: id, operation: "delete") } }
    }

    private func openDatabase() {
        let url = fileURL
        Task { [weak self] in
            let opened = await Task.detached(priority: .utility) { () -> ProviderConfigDB? in
                let database: ProviderConfigDB
                do { database = try ProviderConfigDB() }
                catch {
                    AppLogger(category: "ProviderConfig").error("Could not open the provider database; using JSON storage: \(error)")
                    return nil
                }
                if await database.isEmpty(), !UserDefaults.standard.bool(forKey: "cloudSync.providerV3.migrationCompleted"), FileManager.default.fileExists(atPath: url.path) {
                    if await database.migrateFromLegacyJSON(at: url) { UserDefaults.standard.set(true, forKey: "cloudSync.providerV3.migrationCompleted") }
                }
                return database
            }.value
            guard let self, let opened else { return }
            self.db = opened
            await self.load(adopting: true)
        }
    }
    private func recoverProtectedData() {
        guard degradation != .none else { return }
        let seed = ProviderConfigJSONLoader.read(from: fileURL, builtinID: SystemVoiceProvider.builtinProviderId)
        switch seed.degradation {
        case .none: degradation = .none; publish(seed.config); previousSaved = seed.config; ensureVoiceTemplateModels()
        case .unreadable: return
        case .undecodable:
            guard UIApplication.shared.isProtectedDataAvailable else { return }
            degradation = .none
        }
        if let recoveryObservation { NotificationCenter.default.removeObserver(recoveryObservation); self.recoveryObservation = nil }
        if db == nil { openDatabase() } else { Task { await load(adopting: true) } }
    }
    func reloadFromDisk() async { await load(adopting: false) }
    private func load(adopting: Bool) async {
        let instanceIDs = instances.map(\.id)
        let handle = db.map { database in
            ProviderConfigLoadLifecycle.Database(isEmpty: { await database.isEmpty() }, config: { await database.dumpProviderConfig() }, metadata: {
                var rules: [String: [ThinkingRule]] = [:]
                for id in instanceIDs { let values = await database.loadThinkingRules(instanceId: id); if !values.isEmpty { rules[id] = values } }
                let raw = await database.localKV("legacyUuidMap")
                let aliases = raw.flatMap { try? JSONDecoder().decode([String: String].self, from: Data($0.utf8)) }
                return .init(rules: rules, aliases: aliases)
            })
        }
        guard let read = await loading.read(adopting: adopting, database: handle,
            policy: { .init(enabled: ProviderV3Bootstrap.isEnabled, migrated: UserDefaults.standard.bool(forKey: "cloudSync.providerV3.migrationCompleted")) },
            waitForWrites: { await self.persistence.waitForWrites() }, json: {
                let result = ProviderConfigJSONLoader.read(from: self.fileURL, builtinID: SystemVoiceProvider.builtinProviderId)
                return result.degradation == .none ? result.config : nil
            }), loading.accept(read) else { return }
        if let metadata = read.metadata {
            ruleLoading.invalidate()
            ThinkingRuleCache.shared.replaceAll(metadata.rules)
            if let aliases = metadata.aliases { legacyUuidToCompositeKey = aliases }
        }
        if read.stampMigration { UserDefaults.standard.set(true, forKey: "cloudSync.providerV3.migrationCompleted") }
        switch read.source {
        case .retained: break
        case .json(let value): publish(value); previousSaved = value
        case .database(let value):
            if adopting {
                let plan = ProviderConfigLoadLifecycle.Adoption(value, aliases: legacyUuidToCompositeKey)
                legacyUuidToCompositeKey = plan.aliases; publish(plan.config); previousSaved = plan.config
                if plan.normalized { save() }
                ensureVoiceTemplateModels()
                if let db, !plan.prunedEntryIDs.isEmpty {
                    let snapshot = config
                    persistence.enqueueDatabase {
                        await db.bulkReplace(from: snapshot)
                        for id in plan.prunedEntryIDs {
                            await db.deleteEntryRow(id: id)
                            await ChatStore.shared.markDirty(recordType: "ProviderModelEntryV3", recordId: id, operation: "delete")
                        }
                    }
                }
            } else { publish(value); previousSaved = value }
        }
        objectWillChange.send()
    }
}
