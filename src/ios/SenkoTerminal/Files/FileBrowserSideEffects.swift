#if !targetEnvironment(macCatalyst)
import FileProvider
#endif
import Foundation

/// What other features expect after the browser deletes something (§8.9).
enum FileBrowserSideEffects {
    static let fileProviderDomain = "com.usesenko.app.files"
    /// Guest folders the Files app shows, by FileProvider root key.
    static let exposedGuestRoots: [(path: String, key: String)] = [
        ("/var/senko/shared", "shared"), ("/var/senko/skills", "skills"), ("/var/senko/memory", "memory"),
    ]
    /// Session subfolders that sync as session files.
    static let syncedSessionFolders: Set<String> = ["workspace", "attachments", "browser", "offloads"]

    // MARK: FileProvider

    #if !targetEnvironment(macCatalyst)
    /// The parent item whose enumerator must refresh after `guestPath` is deleted, or nil when
    /// the path is outside the exposed roots.
    static func fileProviderParent(forDeleted guestPath: String) -> NSFileProviderItemIdentifier? {
        let path = GuestPaths.normalize(guestPath)
        for root in exposedGuestRoots {
            if path == root.path { return .rootContainer }
            guard path.hasPrefix(root.path + "/") else { continue }
            let relative = String(path.dropFirst(root.path.count + 1))
            let parent = (relative as NSString).deletingLastPathComponent
            return NSFileProviderItemIdentifier(parent.isEmpty ? root.key : root.key + "/" + parent)
        }
        return nil
    }

    /// Replaced in tests.
    nonisolated(unsafe) static var signalEnumerator: @Sendable (NSFileProviderItemIdentifier) -> Void = { item in
        let domainID = NSFileProviderDomainIdentifier(fileProviderDomain)
        NSFileProviderManager.getDomainsWithCompletionHandler { domains, _ in
            guard let domain = domains.first(where: { $0.identifier == domainID }) else { return }
            NSFileProviderManager(for: domain)?.signalEnumerator(for: item) { _ in }
        }
    }

    static func guestItemDeleted(_ guestPath: String) {
        if let parent = fileProviderParent(forDeleted: guestPath) { signalEnumerator(parent) }
    }
    #else
    static func guestItemDeleted(_ guestPath: String) {}
    #endif

    // MARK: Session files

    /// The session and `<subdir>/<rest>` path for a host entry inside a synced session folder.
    /// Only parent folders are resolved: deleting a link removes the link, never its target.
    static func sessionFile(for url: URL, base: URL) -> (sessionId: String, relPath: String)? {
        let entry = url.standardizedFileURL
        let path = comparable(entry.deletingLastPathComponent()) + "/" + entry.lastPathComponent
        let basePath = comparable(base)
        guard path.hasPrefix(basePath + "/") else { return nil }
        let parts = path.dropFirst(basePath.count + 1).split(separator: "/").map(String.init)
        guard parts.count >= 3, syncedSessionFolders.contains(parts[1]) else { return nil }
        return (parts[0], parts.dropFirst().joined(separator: "/"))
    }

    /// Resolved path with the `/private` firmlink folded, so `/var/…` and `/private/var/…` match.
    private static func comparable(_ url: URL) -> String {
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        return path.hasPrefix("/private/") ? String(path.dropFirst("/private".count)) : path
    }

    /// Queues the cloud delete for a removed session file (found with `sessionFile` before the
    /// delete), then drains the tracker and nudges sync, in that order.
    static func sessionFileDeleted(_ file: (sessionId: String, relPath: String)) async {
        await ChatStore.shared.markSessionFileForCloudDeletion(sessionId: file.sessionId, relPath: file.relPath)
        _ = await SessionFileChangeTracker.shared.drainSession(file.sessionId)
        await SyncCore.shared.scheduleSend()
    }

    // MARK: Diagnostics

    /// A structural trace line (no names) for host writes under the shared, skills and memory roots.
    static func traceHostWrite(_ operation: String, url: URL, size: Int64 = 0) {
        let roots: [(URL, String)] = [
            (AIChatViewModel.senkoSharedPersistentDir, "shared"), (AIChatViewModel.senkoSkillsPersistentDir, "skills"),
            (AIChatViewModel.senkoMemoryPersistentDir, "memory"),
        ]
        let path = url.standardizedFileURL.path
        for (root, key) in roots {
            let base = root.standardizedFileURL.path
            guard path == base || path.hasPrefix(base + "/") else { continue }
            let depth = path.dropFirst(base.count).split(separator: "/").count
            AppLogger(category: "FPSyncTrace").info("browser op=\(operation) root=\(key) depth=\(depth) size=\(size)")
            return
        }
    }
}
