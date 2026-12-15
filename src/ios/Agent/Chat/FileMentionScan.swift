import Foundation

struct FileMentionScanRoot {
    let scope: FileMentionEntry.Scope
    let hostURL: URL
    let linuxPrefix: String
    let mountName: String?
}

/// The main actor may cancel while the serial scan queue is reading a directory.
final class FileMentionScanCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false

    func cancel() {
        lock.lock()
        stopped = true
        lock.unlock()
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }
}

/// A worker-confined traversal with a budget shared by all roots.
final class FileMentionScanner {
    private var remaining: Int
    private let cancelled: () -> Bool
    private let manager: FileManager

    init(budget: Int, manager: FileManager = .default, cancelled: @escaping () -> Bool = { false }) {
        remaining = max(0, budget)
        self.manager = manager
        self.cancelled = cancelled
    }

    /// Keep session/shared publication even for empty layers. Mounts are published
    /// individually, and only the last planned layer completes the scan.
    func run(session: [FileMentionScanRoot], shared: [FileMentionScanRoot], mounts: [FileMentionScanRoot],
             publish: ([FileMentionEntry], String, Bool) -> Void) {
        guard let local = descendants(session, depth: .max) else { return }
        publish(local, "session", false)
        guard let common = descendants(shared, depth: .max) else { return }
        publish(common, "shared", mounts.isEmpty)
        var useFallbackDate = false
        for (index, root) in mounts.enumerated() {
            guard !cancelled() else { return }
            let modified = useFallbackDate ? Date.distantPast :
                (try? root.hostURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let selfEntry = FileMentionEntry(linuxPath: root.linuxPrefix, scope: .mount,
                                            mountName: root.mountName, modifiedAt: modified, isDirectory: true)
            guard let children = descendants([root], depth: 3) else { return }
            publish([selfEntry] + children, "mount[\(root.mountName ?? "?")]", index == mounts.count - 1)
            // Preserve the inexpensive root-only fallback after budget exhaustion.
            useFallbackDate = remaining == 0
        }
    }

    func descendants(_ roots: [FileMentionScanRoot], depth: Int) -> [FileMentionEntry]? {
        var found: [FileMentionEntry] = []
        for root in roots {
            guard !cancelled() else { return nil }
            if remaining == 0 { break }
            guard manager.fileExists(atPath: root.hostURL.path),
                  let walker = manager.enumerator(at: root.hostURL.resolvingSymlinksInPath(), includingPropertiesForKeys: Self.keys,
                                                  options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            while remaining > 0 {
                guard !cancelled() else { return nil }
                guard let item = walker.nextObject() as? URL else { break }
                if walker.level > depth {
                    walker.skipDescendants()
                    continue
                }
                let metadata = try? item.resourceValues(forKeys: Set(Self.keys))
                let directory = metadata?.isDirectory ?? false
                if directory && Self.excludedDirectories.contains(item.lastPathComponent) {
                    walker.skipDescendants()
                    continue
                }
                // Enumeration depth gives the relative components even when
                // Foundation changes the root spelling (/var versus /private/var).
                let relative = item.pathComponents.suffix(walker.level).joined(separator: "/")
                guard !relative.isEmpty else { continue }
                found.append(FileMentionEntry(
                    linuxPath: "\(root.linuxPrefix)/\(relative)", scope: root.scope, mountName: root.mountName,
                    modifiedAt: metadata?.contentModificationDate ?? .distantPast, isDirectory: directory
                ))
                remaining -= 1
            }
        }
        return cancelled() ? nil : found
    }

    private static let keys: [URLResourceKey] = [.isDirectoryKey, .contentModificationDateKey, .isRegularFileKey]
    private static let excludedDirectories: Set<String> = [
        ".git", ".svn", ".hg", "node_modules", ".venv", "venv", "__pycache__",
        ".build", ".gradle", ".idea", ".tox", ".mypy_cache", ".pytest_cache", ".ruff_cache",
    ]
}

/// Main-actor-owned fresh results. Previous rows fill gaps only until completion.
struct FileMentionScanSnapshot {
    private var fresh: [FileMentionEntry] = []
    private var paths = Set<String>()

    mutating func merge(_ batch: [FileMentionEntry], previous: [FileMentionEntry], done: Bool) -> [FileMentionEntry] {
        for entry in batch where paths.insert(entry.linuxPath).inserted { fresh.append(entry) }
        var visible = fresh
        if !done {
            var visiblePaths = paths
            visible.append(contentsOf: previous.filter { visiblePaths.insert($0.linuxPath).inserted })
        }
        let sorted = visible.sorted { priority($0) < priority($1) }
        if done { self = FileMentionScanSnapshot() }
        return sorted
    }

    private func priority(_ entry: FileMentionEntry) -> (Int, Int, Int, Double) {
        (entry.scope.rawValue, FileMentionRanking.isScopeRoot(entry) ? 0 : 1,
         entry.isDirectory ? 1 : 0, -entry.modifiedAt.timeIntervalSinceReferenceDate)
    }
}
