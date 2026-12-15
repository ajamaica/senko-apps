import Foundation

private let iCloudLogger = AppLogger(category: "iCloud")

/// Recent-delete tombstones, the guard that keeps a just-deleted record from
/// coming back [T-icloud-deleted-session-resurrection,
/// T-icloud-record-delete-resurrection].
///
/// A local delete reaches CloudKit asynchronously. Until it lands,
/// fetchRecentV2 can pull the still-live cloud copy back and the inbound
/// merge would re-insert it. A tombstone remembers when the id was deleted;
/// an inbound copy that is not newer than that (plus a little clock-skew
/// slack) is the deleted record echoing back and is refused.
///
/// Two tables: `deleted_session_tombstones` covers a session and everything
/// under it, `deleted_record_tombstones` covers single records of the types
/// in `SyncRecordTypes.tombstonedOnDelete`. Ids are UUIDs, so an old
/// tombstone never blocks a new record; both tables are pruned after 30 days.
struct DeletionTombstones {
    let sql: SyncSQL

    /// How far an inbound timestamp may run ahead of the deletion and still
    /// count as the deleted copy.
    static let clockSkewSlack: TimeInterval = 5
    static let retention: TimeInterval = 30 * 24 * 60 * 60

    // MARK: - Sessions

    func recordSession(_ sessionId: String, deletedAt: Date) {
        sql.write("INSERT OR REPLACE INTO deleted_session_tombstones (session_id, deleted_at) VALUES (?, ?)",
                  [.text(sessionId), .time(deletedAt)])
    }

    func sessionDeletedAt(_ sessionId: String) -> Date? {
        sql.firstRow("SELECT deleted_at FROM deleted_session_tombstones WHERE session_id = ? LIMIT 1",
                     [.text(sessionId)]) { Date(timeIntervalSince1970: $0.real(0)) }
    }

    func blocksSession(_ sessionId: String, remoteUpdatedAt: Date) -> Bool {
        Self.isEcho(remoteUpdatedAt, of: sessionDeletedAt(sessionId))
    }

    // MARK: - Single records

    func recordRecord(type: String, id: String, deletedAt: Date) {
        sql.write("INSERT OR REPLACE INTO deleted_record_tombstones (record_type, record_id, deleted_at) VALUES (?, ?, ?)",
                  [.text(type), .text(id), .time(deletedAt)])
    }

    func recordDeletedAt(type: String, id: String) -> Date? {
        sql.firstRow("SELECT deleted_at FROM deleted_record_tombstones WHERE record_type = ? AND record_id = ? LIMIT 1",
                     [.text(type), .text(id)]) { Date(timeIntervalSince1970: $0.real(0)) }
    }

    func blocksRecord(type: String, id: String, remoteUpdatedAt: Date) -> Bool {
        Self.isEcho(remoteUpdatedAt, of: recordDeletedAt(type: type, id: id))
    }

    private static func isEcho(_ remote: Date, of deletedAt: Date?) -> Bool {
        guard let deletedAt else { return false }
        return remote.timeIntervalSince1970 <= deletedAt.timeIntervalSince1970 + clockSkewSlack
    }

    // MARK: - Housekeeping

    /// Drop tombstones past the retention window. Runs on every schema pass.
    func pruneExpired(now: Date = Date()) {
        let cutoff = now.timeIntervalSince1970 - Self.retention
        for table in ["deleted_session_tombstones", "deleted_record_tombstones"] {
            sql.write("DELETE FROM \(table) WHERE deleted_at < ?", [.real(cutoff)])
        }
    }

    /// Clear every tombstone keyed by `sessionId`, so a backup restore can put
    /// the session back. The record table is matched on id alone, which
    /// clears every type that shares it.
    func clearForRestore(sessionId: String) {
        sql.write("DELETE FROM deleted_session_tombstones WHERE session_id = ?", [.text(sessionId)])
        sql.write("DELETE FROM deleted_record_tombstones WHERE record_id = ?", [.text(sessionId)])
    }

    /// Sessions a peer tombstoned (`remote_tombstoned_at` set); diagnostic.
    func remotelyTombstonedSessionIds() -> [String] {
        sql.rows("SELECT id FROM sessions WHERE remote_tombstoned_at IS NOT NULL") { $0.optionalText(0) }
            .compactMap { $0 }
    }

    // MARK: - Cloud deletion queue

    /// Queue op=delete rows for a session and everything it owns in the cloud:
    /// messages, compact markers and every workspace file. Must run before
    /// the local rows and files go, since it enumerates them. Peers apply
    /// these as hard deletes (TombstoneManager.applyRemoteSessionDeletion).
    func queueCloudDeletion(ofSession sessionId: String, sessionDir: URL, ledger: SyncDirtyLedger) {
        guard ledger.isTracking else { return }
        ledger.mark(type: "Session", id: sessionId, operation: "delete")
        for messageId in sql.messageIds(inSession: sessionId) {
            ledger.mark(type: "Message", id: messageId, operation: "delete")
        }
        for markerId in sql.markerIds(inSession: sessionId) {
            ledger.mark(type: "CompactMarker", id: markerId, operation: "delete")
        }
        let files = SessionFileScan.allPaths(under: sessionDir)
        for path in files {
            ledger.mark(type: "SessionFile", id: "\(sessionId):\(path)", operation: "delete")
        }
        iCloudLogger.info("[iCloud] deleteSession \(sessionId.prefix(8)) → cloud delete queued: \(files.count) SessionFile records (in addition to Session/Message/CompactMarker tombstones)")
    }

    /// Queue the cloud delete for one workspace file the user removed.
    /// `relPath` is `"<subdir>/<rest>"`.
    func queueCloudDeletion(ofFile relPath: String, inSession sessionId: String, ledger: SyncDirtyLedger) {
        guard ledger.isTracking, !sessionId.isEmpty, !relPath.isEmpty else { return }
        ledger.mark(type: "SessionFile", id: "\(sessionId):\(relPath)", operation: "delete")
    }
}
