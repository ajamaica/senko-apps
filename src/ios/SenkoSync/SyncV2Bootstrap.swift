import Foundation

private let bootLogger = AppLogger(category: "iCloud")

/// Turns iCloud sync v2 on at launch and on hot enable, and owns its master
/// switch (icloud-sync spec §5.1).
enum SyncV2Bootstrap {
    static let enabledKey = "cloudSync.v2.enabled"
    static let legacyEnabledKey = "cloudSync.enabled"
    static let legacyCleanupDoneKey = "cloudSync.v1LegacyCleanupDone"
    static let migrationRequestedKey = "cloudSync.v2.migrationRequested"
    static let bootDelay: TimeInterval = 15

    /// v1 keys removed by the one-time cleanup, plus every key starting
    /// `cloudSync.device.`.
    static let legacyV1Keys = ["cloudSync.syncSessions", "cloudSync.syncFiles", "cloudSync.syncSkills",
                               "cloudSync.syncProviders", "cloudSync.syncEnvironments", "cloudSync.maxSyncFileSize",
                               "cloudSync.backfillDone.v1"]
    static let legacyV1KeyPrefix = "cloudSync.device."

    // MARK: Master switch

    /// The master switch. When unset it inherits the v1 switch (only a real
    /// Bool counts), else off, and the result is persisted.
    static var isEnabled: Bool {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: enabledKey) == nil {
            let inherited = defaults.object(forKey: legacyEnabledKey) as? Bool ?? false
            defaults.set(inherited, forKey: enabledKey)
        }
        return defaults.bool(forKey: enabledKey)
    }

    /// Turning sync off stops the core (queued uploads stay in the ledger);
    /// turning it on starts it (bootstrap is idempotent).
    static func setEnabled(_ enabled: Bool) {
        let was = isEnabled
        UserDefaults.standard.set(enabled, forKey: enabledKey)
        guard was != enabled else { return }
        Task { @MainActor in
            if enabled {
                await startIfEnabled()
            } else {
                Boot.shared.cancel()
                SyncCore.shared.stop()
                SyncDirtyScanner.shared.stop()
            }
        }
    }

    static var isMigrationRequested: Bool {
        isMigrationRequested(in: .standard)
    }

    static func setMigrationRequested(_ requested: Bool) {
        setMigrationRequested(requested, in: .standard)
    }

    static func isMigrationRequested(in defaults: UserDefaults) -> Bool {
        defaults.bool(forKey: migrationRequestedKey)
    }

    static func setMigrationRequested(_ requested: Bool, in defaults: UserDefaults) {
        defaults.set(requested, forKey: migrationRequestedKey)
    }

    // MARK: v1 cleanup

    /// Once per install: settle the master switch from the v1 one, delete the
    /// v1 keys, and delete the v1 state files off the main thread.
    static func cleanUpLegacyV1IfNeeded() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: legacyCleanupDoneKey) else { return }
        _ = isEnabled
        defaults.removeObject(forKey: legacyEnabledKey)
        for key in legacyV1Keys { defaults.removeObject(forKey: key) }
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(legacyV1KeyPrefix) {
            defaults.removeObject(forKey: key)
        }
        defaults.set(true, forKey: legacyCleanupDoneKey)
        Task.detached(priority: .utility) {
            let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first!
            let paths = ["SenkoChat/sync_state.json", "SenkoChat/sync_etag_cache", "SenkoChat/sync_etag_global.plist",
                         "SenkoChat/sync_record_cache.bin", "Logs/sync-log.json"]
            for path in paths { try? FileManager.default.removeItem(at: library.appendingPathComponent(path)) }
        }
        bootLogger.info("[SyncV2Bootstrap] v1 cleanup done")
    }

    // MARK: Start

    /// Called at launch, on hot enable and by the migration engine. Registers
    /// types, hydrators and the iCloud transport at once; the core starts
    /// after a 15 s boot delay.
    @MainActor
    static func startIfEnabled() async {
        cleanUpLegacyV1IfNeeded()
        guard isEnabled else { return }
        SyncedTypesBootstrap.registerAll()
        await ChatStore.shared.setSyncZoneName(DeviceIdentity.zoneName)
        await ChatStoreSyncHydrators.registerAll()
        let core = SyncCore.shared
        core.register(ICloudSharedZoneTransport())
        Boot.shared.schedule(core: core)
    }

    /// The single pending boot. A second `startIfEnabled` while one is
    /// pending, or while the core runs, does nothing more.
    @MainActor
    final class Boot {
        static let shared = Boot()
        private var task: Task<Void, Never>?

        func schedule(core: SyncCore) {
            guard task == nil, !core.isRunning else { return }
            core.bootDelayUntil = Date().addingTimeInterval(SyncV2Bootstrap.bootDelay)
            task = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: SyncCore.nanoseconds(SyncV2Bootstrap.bootDelay))
                defer { self?.task = nil }
                guard !Task.isCancelled, SyncV2Bootstrap.isEnabled else {
                    core.bootDelayUntil = nil
                    return
                }
                await SyncV2Bootstrap.runBootSteps(core: core)
            }
        }

        func cancel() {
            task?.cancel()
            task = nil
            SyncCore.shared.bootDelayUntil = nil
        }
    }

    /// Each step runs even if an earlier one did nothing; none of them throw.
    /// Sync switched off part-way (the core stopped or the switch flipped)
    /// ends the sequence, so nothing is started after a disable.
    @MainActor
    private static func runBootSteps(core: SyncCore) async {
        await core.start()
        core.bootDelayUntil = nil
        func stillOn() -> Bool { isEnabled && core.isRunning && !Task.isCancelled }
        guard stillOn() else { return }
        await ChatStore.shared.markDirty(recordType: "SyncDevice", recordId: DeviceIdentity.deviceId)
        if isMigrationRequested, stillOn() {
            // Long-running (it waits for the ledger to drain): not awaited.
            Task { @MainActor in await MigrationEngine.shared.runIfNeeded() }
        }
        guard stillOn() else { return }
        await ICloudSharedZoneTransport.seedSenkoZonesIfNeeded()
        guard stillOn() else { return }
        SyncDirtyScanner.shared.start()
        await core.sendNow(trigger: .manual)
        bootLogger.info("[SyncV2Bootstrap] boot steps done running=\(core.isRunning)")
    }
}
