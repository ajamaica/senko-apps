import Foundation

private let forceLogger = AppLogger(category: "iCloud")

/// The "Force Sync" buttons of the provider, memory and soul screens
/// (icloud-sync spec §7.4). Marking queues local records for upload;
/// `bidirectionalSync` then sends and re-downloads everything (heavy: it
/// resets the engine state, R11).
enum ForceSyncHelper {
    /// Sends now, then re-downloads everything, in the background. The
    /// argument is ignored (every type is synced). Returns 0 at once.
    @discardableResult
    static func bidirectionalSync(recordTypes: [String]) async -> Int {
        forceLogger.info("[ForceSync] bidirectional sync requested (\(recordTypes.joined(separator: ",")))")
        // Local edits go up first, so the full download that follows can't overwrite them.
        Task { @MainActor in
            await SyncCore.shared.sendNow(trigger: .manual)
            await SyncCore.shared.fullFetchAndReconcile(trigger: .manual)
        }
        return 0
    }

    /// Marks `GLOBAL.md` (if present) and the daily logs of the last 30 days.
    @discardableResult
    static func markMemoryDirty() async -> Int {
        let dir = AIChatViewModel.senkoMemoryPersistentDir
        let fm = FileManager.default
        var count = 0
        if fm.fileExists(atPath: dir.appendingPathComponent("GLOBAL.md").path) {
            await ChatStore.shared.markDirty(recordType: "MemoryGlobalV2", recordId: "memory-global")
            count += 1
        }
        for day in SyncDirtyScanner.recentDailyKeys(now: Date())
        where fm.fileExists(atPath: dir.appendingPathComponent("\(day).md").path) {
            await ChatStore.shared.markDirty(recordType: "MemoryDailyV2", recordId: day)
            count += 1
        }
        return count
    }

    /// Marks the legacy provider file, every instance, model entry (by its
    /// row uuid), group and custom thinking rule, and resets the provider
    /// poll anchors so their full history is pulled again.
    @discardableResult
    static func markProvidersDirty() async -> Int {
        let (instanceIds, entryIds, groupIds, database) = await MainActor.run {
            let store = ProviderConfigStore.shared
            return (store.instances.map(\.id), store.modelEntries.map(\.uuid), store.modelGroups.map(\.id), store.db)
        }
        let ruleIds = await database?.allCustomThinkingRuleIds() ?? []
        let chat = ChatStore.shared
        await chat.markDirty(recordType: "ProviderConfig", recordId: "provider-config")
        for id in instanceIds { await chat.markDirty(recordType: "ProviderInstanceV3", recordId: id) }
        for id in entryIds { await chat.markDirty(recordType: "ProviderModelEntryV3", recordId: id) }
        for id in groupIds { await chat.markDirty(recordType: "ProviderModelGroupV3", recordId: id) }
        for id in ruleIds { await chat.markDirty(recordType: "ProviderThinkingRuleV3", recordId: id) }
        ICloudSharedZoneTransport.resetProviderConfigAnchors()
        return 1 + instanceIds.count + entryIds.count + groupIds.count + ruleIds.count
    }

    /// Marks the soul when `SOUL.md` exists. Returns 1 or 0.
    @discardableResult
    static func markSoulDirty() async -> Int {
        guard FileManager.default.fileExists(atPath: SoulStore.fileURL.path) else { return 0 }
        await ChatStore.shared.markDirty(recordType: "SoulV2", recordId: "soul")
        return 1
    }
}
