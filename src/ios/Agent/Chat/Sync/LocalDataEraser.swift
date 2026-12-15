import Foundation

/// User-requested erasure of this device's conversations.
///
/// This is not a delete: nothing reaches CloudKit and no tombstone is left,
/// because the normal delete helpers would queue cloud deletions for every
/// session. The caller stops sync and running work first.
struct LocalDataEraser {
    let sql: SyncSQL
    let mediaBase: URL

    private static let domain = "SenkoLocalErase"

    private static func failure(_ code: Int, _ message: String) -> NSError {
        NSError(domain: domain, code: code, userInfo: [NSLocalizedDescriptionKey: message])
    }

    /// Removes the session directories, then every conversation row and its
    /// ledger rows in one transaction. Returns the erased session ids.
    func erase(sessionIds: [String]) throws -> [String] {
        // Resolve every directory before touching anything, so one bad id
        // aborts the whole erase rather than half of it.
        let directories = try sessionIds.map { try Self.conversationDirectory(base: mediaBase, id: $0) }
        let files = FileManager.default
        // removeItem on a symlinked session dir removes the link, not its target.
        for directory in directories where files.fileExists(atPath: directory.path) {
            try files.removeItem(at: directory)
        }

        let statements = ["DELETE FROM webapp_shortcuts WHERE source_session_id IN (SELECT id FROM sessions)"]
            + ["messages", "compact_markers", "sessions", "folders"].map { "DELETE FROM \($0)" }
            + ["DELETE FROM sync_dirty_records WHERE record_type IN (\(SyncSQL.quotedList(SyncRecordTypes.conversationRows)))"]
        try run("BEGIN IMMEDIATE")
        do {
            try statements.forEach(run)
            try run("COMMIT")
        } catch {
            try? run("ROLLBACK")
            throw error
        }
        return sessionIds
    }

    private func run(_ statement: String) throws {
        guard sql.execute(statement) else {
            throw Self.failure(2, "Some local data could not be erased. Please try again.")
        }
    }

    /// The store is unusable before first unlock; erasing then would erase nothing.
    static func unavailable() -> NSError {
        failure(1, "Conversation storage is unavailable. Unlock your device and try again.")
    }

    /// `base/<id>`, refusing any id that could leave `base`.
    static func conversationDirectory(base: URL, id: String) throws -> URL {
        let escapes = id.isEmpty || id == "." || id == ".."
            || id.contains("/") || id.contains("\\") || id.contains("\0")
        if escapes {
            throw failure(3, "A conversation has an invalid file location. No data was erased.")
        }
        return base.appendingPathComponent(id, isDirectory: true)
    }
}
