import Foundation

private let tombstoneLogger = AppLogger(category: "iCloud")

/// Inbound session deletions (icloud-sync spec §6.1).
///
/// Sync v2 has no soft session tombstones: an inbound `SessionV2` delete
/// hard-deletes the local session (row, messages, markers and its file
/// folder) and queues nothing back. Local deletes are protected against
/// echoes by `deleted_session_tombstones` in `ChatStore`, not here.
@MainActor
final class TombstoneManager {
    static let shared = TombstoneManager()

    private let store: ChatStore

    init(store: ChatStore = .shared) {
        self.store = store
    }

    /// Applies a peer's session delete. A session that doesn't exist locally
    /// is left alone. Returns whether a local session was deleted.
    @discardableResult
    func applyRemoteSessionDeletion(sessionId: String) async -> Bool {
        guard !sessionId.isEmpty, await store.sessionExists(id: sessionId) else { return false }
        await store.deleteSessionLocalOnly(sessionId)
        tombstoneLogger.info("[Tombstone] applied remote session delete id=\(sessionId.prefix(20))")
        return true
    }

    /// Always false: v2 never soft-tombstones a session. Kept for the debug
    /// RPC.
    func isTombstoned(sessionId: String) async -> Bool { false }

    /// Sessions whose legacy `remote_tombstoned_at` column is set. Nothing
    /// writes that column any more; listed for diagnostics only.
    func allTombstonedSessionIds() async -> [String] {
        await store.tombstonedSessionIds()
    }
}
