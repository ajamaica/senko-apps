import Foundation

/// What the provider list shows for one instance's credentials: the status
/// dot and the subtitle, computed by one Keychain probe.
///
/// Row bodies must not touch the Keychain (main-thread Keychain IPC caused
/// hangs), so the probe result is cached per instance and reused until the
/// store's `authRevision` changes, the 15 s backstop passes, or the cache is
/// cleared on foreground and iCloud Keychain changes.
final class ProviderRowCredentialCache: @unchecked Sendable {
    struct Display: Equatable, Sendable {
        var isConfigured: Bool
        var summary: String
    }

    static let shared = ProviderRowCredentialCache()

    private struct Entry {
        var revision: UInt
        var storedAt: Date
        var display: Display
    }

    private let lock = NSLock()
    private let lifetime: TimeInterval
    private let now: () -> Date
    private var entries: [String: Entry] = [:]
    /// Bumped by every invalidation, so a probe that started before one
    /// cannot put its now-stale result back.
    private var epoch = 0

    init(lifetime: TimeInterval = 15, now: @escaping () -> Date = Date.init) {
        self.lifetime = lifetime
        self.now = now
    }

    /// The cached display for `id`, or the result of `probe` on a miss. The
    /// probe runs outside the lock so a slow Keychain read never blocks other rows.
    func value(for id: String, revision: UInt, probe: () -> Display) -> Display {
        let current = now()
        let (hit, startEpoch): (Display?, Int) = lock.withLock {
            guard let entry = entries[id], entry.revision == revision,
                  current.timeIntervalSince(entry.storedAt) < lifetime else { return (nil, epoch) }
            return (entry.display, epoch)
        }
        if let hit { return hit }
        let display = probe()
        lock.withLock {
            // Another row may have stored a newer revision, or the cache may
            // have been cleared, while this probe ran; never roll either back.
            guard epoch == startEpoch else { return }
            if let existing = entries[id], existing.revision > revision { return }
            entries[id] = Entry(revision: revision, storedAt: current, display: display)
        }
        return display
    }

    func invalidate(_ id: String) {
        lock.withLock {
            epoch &+= 1
            _ = entries.removeValue(forKey: id)
        }
    }

    func invalidateAll() {
        lock.withLock {
            epoch &+= 1
            entries.removeAll()
        }
    }
}
