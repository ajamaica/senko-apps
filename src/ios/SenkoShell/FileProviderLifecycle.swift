import Foundation
#if !targetEnvironment(macCatalyst)
import FileProvider
#endif

@MainActor enum FileProviderLifecycle {
    #if !targetEnvironment(macCatalyst)
    static let domain = NSFileProviderDomain(
        identifier: NSFileProviderDomainIdentifier(rawValue: "com.usesenko.app.files"), displayName: "Senko")
    #endif
    private static let generation = 3
    private static let generationKey = "fileProviderResetGeneration"
    private static let log = AppLogger(category: "FileProvider lifecycle")
    private(set) static var isRegistering = false

    static func register() {
        guard !isRegistering else { return }
        isRegistering = true
        Task {
            defer { isRegistering = false }
            do { try await reconcile() }
            catch { log.error("FileProvider setup will retry: \(error.localizedDescription)") }
        }
    }

    static func signal() {
        #if !targetEnvironment(macCatalyst)
        guard let manager = NSFileProviderManager(for: domain) else { return }
        for item in [NSFileProviderItemIdentifier.rootContainer, .workingSet] {
            manager.signalEnumerator(for: item) { error in
                if let error { log.error("FileProvider refresh failed: \(error.localizedDescription)") }
            }
        }
        #endif
    }

    private static func reconcile() async throws {
        let root = AIChatViewModel.senkoAppGroupRoot
        let backup = AIChatViewModel.senkoConfigRoot.appendingPathComponent("_reset_backup_v3", isDirectory: true)
        try await disk { try prepare(root: root, backup: backup) }
        SoulStore.ensureExists()
        SoulStore.refreshCache()
        #if targetEnvironment(macCatalyst)
        try await finishRecovery(root: root, backup: backup)
        #else
        let domains = try await registeredDomains()
        let registered = domains.contains { $0.identifier == domain.identifier }
        if registered, UserDefaults.standard.integer(forKey: generationKey) < generation {
            // Retain any previous recovery data until it has been restored. A
            // failed reset must not snapshot an empty live tree over its backup.
            try await disk { _ = try ProviderRecoveryFiles.snapshot(root: root, backup: backup) }
            try await remove(domain, allFiles: true)
            try await disk { try ProviderRecoveryFiles.restore(backup: backup, root: root) }
            try await add()
            try await finishRecovery(root: root, backup: backup)
        } else if registered {
            try await finishRecovery(root: root, backup: backup)
        } else {
            for stale in domains where stale.identifier.rawValue.contains("com.usesenko") {
                do { try await remove(stale, allFiles: false) }
                catch { log.warning("Old FileProvider domain cleanup failed; continuing registration: \(error.localizedDescription)") }
            }
            try await add()
            try await finishRecovery(root: root, backup: backup)
        }
        #endif
    }

    private static func finishRecovery(root: URL, backup: URL) async throws {
        try await disk {
            if try ProviderRecoveryFiles.exists(backup) {
                try ProviderRecoveryFiles.restore(backup: backup, root: root)
                guard try ProviderRecoveryFiles.containsSnapshot(root: root, backup: backup) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                try FileManager.default.removeItem(at: backup)
            }
        }
        // No successful marker until both registration and recovery succeed.
        UserDefaults.standard.set(generation, forKey: generationKey)
        signal()
    }

    nonisolated private static func prepare(root: URL, backup: URL) throws {
        if try ProviderRecoveryFiles.exists(backup) {
            try ProviderRecoveryFiles.restore(backup: backup, root: root)
            guard try ProviderRecoveryFiles.containsSnapshot(root: root, backup: backup) else {
                throw CocoaError(.fileReadCorruptFile)
            }
        }
        for folder in ProviderRecoveryFiles.folders {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        let stray = root.appendingPathComponent("shared/NSFileProviderWorkingSetContainerItemIdentifier")
        var directory: ObjCBool = false
        if FileManager.default.fileExists(atPath: stray.path, isDirectory: &directory), directory.boolValue {
            try FileManager.default.removeItem(at: stray)
        }
    }

    private static func disk(_ operation: @escaping @Sendable () throws -> Void) async throws {
        try await Task.detached(priority: .utility, operation: operation).value
    }

    #if !targetEnvironment(macCatalyst)
    private static func registeredDomains() async throws -> [NSFileProviderDomain] {
        try await withCheckedThrowingContinuation { continuation in
            NSFileProviderManager.getDomainsWithCompletionHandler { domains, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: domains) }
            }
        }
    }

    private static func add() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            NSFileProviderManager.add(domain) { error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            }
        }
    }

    private static func remove(_ domain: NSFileProviderDomain, allFiles: Bool) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let completion: (Error?) -> Void = { error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            }
            if allFiles { NSFileProviderManager.remove(domain, mode: .removeAll) { _, error in completion(error) } }
            else { NSFileProviderManager.remove(domain, completionHandler: completion) }
        }
    }
    #endif
}
