import Foundation
import AppIntents

@MainActor enum AppLaunchSequence {
    #if DEBUG
    private static var acquiredHangLogger = false
    #endif

    static func appear(share: ShareCoordinator) {
        ConfigRegistry.shared.registerBuiltinsIfNeeded()
        SenkoSpotlightIndex.shared.start()
        ShortcutNotificationDelegate.shared.register()
        if #available(iOS 17.0, *) { SenkoShortcutsProvider.updateAppShortcutParameters() }
        LoggingManager.shared.startIfEnabled()
        #if DEBUG
        if !acquiredHangLogger {
            acquiredHangLogger = true
            StreamingHangLogger.shared.acquire(reason: "app launch")
        }
        #endif
        BackupLaunchTasks.run()
        let providers = ProviderConfigStore.shared
        ProviderMigration.migrateIfNeeded(store: providers)
        providers.refreshAllModelsIfNeeded()
        providers.migrateVoiceModalityIfNeeded()
        Task { await providers.createDefaultGroupIfNeeded() }
        share.checkForPendingShare()
        BackgroundKeepAliveManager.shared.setup()
        NetworkMonitor.shared.start()
        AppStorageLifecycle.recordBuildForFileProvider()
        FileProviderLifecycle.register()
        AppStorageLifecycle.migrateLegacyDirectories()
        AppStorageLifecycle.logContainerPaths()
        #if !targetEnvironment(macCatalyst)
        AppGroupChangeWatcher.shared.start()
        #endif
        MountedFoldersManager.shared.activateAll()
        if #available(iOS 17.0, *) { Task { await SyncV2Bootstrap.startIfEnabled() } }
    }
    #if DEBUG
    static func exportAccountDiagnosticIfRequested() async {
        guard ProcessInfo.processInfo.arguments.contains("--senko-account-diagnostic") else { return }
        do {
            let account: SenkoBillingAccount = try await SenkoAPIClient.get("v1/billing/account")
            let encoder = JSONEncoder()
            encoder.keyEncodingStrategy = .convertToSnakeCase
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let directory = try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask,
                                                       appropriateFor: nil, create: true)
            try encoder.encode(account).write(to: directory.appendingPathComponent("senko-account.json"), options: .atomic)
        } catch {
            AppLogger(category: "Account diagnostic").warning("Account metadata export failed: \(error.localizedDescription)")
        }
    }
    #endif

}
