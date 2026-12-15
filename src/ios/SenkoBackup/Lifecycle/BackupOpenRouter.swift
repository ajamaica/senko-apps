import Foundation

private let logger = AppLogger(category: "Backup")

/// Handles a `.senkobak` / `.minisbak` opened from Files, AirDrop or a share
/// sheet: copies it into tmp and publishes it for the root-level restore sheet.
@MainActor
final class BackupOpenRouter: ObservableObject {
    static let shared = BackupOpenRouter()

    struct PendingPackage: Identifiable, Equatable {
        let id = UUID()
        let url: URL
    }

    /// Observed by the window root. Only the user's own dismissal sets it to nil.
    @Published var pendingPackage: PendingPackage? {
        didSet {
            if let old = oldValue, old.url != pendingPackage?.url { Self.unprotect(old.url) }
        }
    }

    // Copies the router staged, kept safe from the launch tmp sweep.
    nonisolated(unsafe) private static var protected = Set<String>()
    nonisolated private static let protectedLock = NSLock()

    nonisolated static var protectedPaths: Set<String> {
        protectedLock.lock()
        defer { protectedLock.unlock() }
        return protected
    }

    nonisolated private static func protect(_ url: URL) {
        protectedLock.lock()
        protected.insert(url.standardizedFileURL.path)
        protectedLock.unlock()
    }

    nonisolated private static func unprotect(_ url: URL) {
        protectedLock.lock()
        protected.remove(url.standardizedFileURL.path)
        protectedLock.unlock()
    }

    /// True when `url` is a backup package and was taken over. Must be tried
    /// before any other URL route, or the package would be attached to a chat.
    @discardableResult
    static func handle(_ url: URL) -> Bool {
        guard url.isFileURL, BackupPackageName.isPackage(url) else { return false }
        let target = FileManager.default.temporaryDirectory.appendingPathComponent("opened-\(UUID().uuidString).senkobak")
        do {
            try copyIn(url, to: target)
        } catch {
            logger.error("[Backup] could not open \(url.lastPathComponent): \(error.localizedDescription)")
            return false
        }
        protect(target)
        NotificationCenter.default.post(name: .dismissAllImmersivePresentations, object: nil)
        // Give dismissed covers time to go before the sheet presents.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 350_000_000)
            shared.pendingPackage = PendingPackage(url: target)
        }
        return true
    }

    /// A security-scoped, coordinated read, so iCloud placeholders download.
    nonisolated static func copyIn(_ source: URL, to target: URL) throws {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        try? fm.removeItem(at: target)
        var coordinationError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinationError) { readable in
            do { try fm.copyItem(at: readable, to: target) } catch { copyError = error }
        }
        if let error = coordinationError ?? copyError { throw error }
    }
}

/// Everything the app runs for backups at launch, in a safe order.
enum BackupLaunchTasks {
    @MainActor private static var didRun = false

    /// Once per process: the root view's onAppear can fire again mid-run, and
    /// none of these may touch a backup or restore that is live.
    @MainActor
    static func run() {
        guard !didRun else { return }
        didRun = true
        BackupDelivery.migrateLegacySharedBackups()
        BackupLegacyRemoteCleanup.runAtLaunch()
        if BackupRestoreJournal.reconcileAtLaunch() != nil {
            Task { await ProviderConfigStore.shared.reloadFromDisk() }
        }
        BackupExportJournal.sweepAbandoned()
        BackupHistory.shared.reconcileInterrupted()
    }
}
