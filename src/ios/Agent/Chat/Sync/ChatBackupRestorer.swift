import Foundation

private let logger = AppLogger(category: "ChatStore")

extension ChatStore {
    /// What one restore write did.
    enum RestoreOutcome {
        case inserted
        case updated
        case skippedLocalNewer
        case skippedNoParent
        /// An agent owns this session; restore cannot change its transcript or files.
        case skippedSessionRunning
    }
}

/// A message row from a backup package.
struct RestoredMessage {
    let id: String
    let sessionId: String
    let role: String
    let partsJson: String
    let createdAt: Date
    let tokenUsageJson: String?
    /// The original position; restored as-is, never re-derived.
    let sortOrder: Int
    let reasoningContent: String?
    let streamInterruptCount: Int
    let updatedAt: Date
    /// [T-token-attribution-snapshot] nil for packages from before the fields.
    let modelId: String?
    let modelDisplayName: String?
    let providerType: String?
    let providerInstanceId: String?
}

/// The restore side of backups (docs/backup-restore-design.md §8.3).
///
/// Restored rows are this device's own data, so this deliberately does not go
/// through the sync merges, which differ in three ways that are right for
/// sync and wrong here:
///
///  1. The sync insert stamps `remote_origin_device_id`, which shows the ☁️
///     badge and makes the row deletable as "from that device". Restored rows
///     leave it NULL.
///  2. The sync merges drop anything a recent-delete tombstone covers. A user
///     restoring a backup to recover what they deleted must not get a
///     "success" with rows missing, so the importer clears the tombstone
///     first (`clearRestoreTombstone`) and nothing here consults it.
///  3. Sync silently skips a session whose agent loop is running. Restore
///     refuses it instead and reports it (`skippedSessionRunning`).
///
/// Conflicts are last writer wins on `updated_at` (§8.2's Merge mode), so a
/// second run is a no-op. Nothing here writes the pushed ledger or tombstones.
struct ChatBackupRestorer {
    let sql: SyncSQL
    let sessions: SessionRepository
    let markers: CompactMarkerRepository

    /// Upsert a session as locally authored.
    func restore(_ session: ChatSession, memoryEnabled: Bool, modelBinding: String?) -> ChatStore.RestoreOutcome {
        guard !Self.isRunning(session.id) else { return .skippedSessionRunning }
        sessions.invalidateListCache()

        let incoming = session.updatedAt.timeIntervalSince1970
        let fields: [SQLArg] = [.optionalText(session.title), .optionalText(session.category), .text(session.modelId),
                                .real(incoming), .flag(memoryEnabled), .optionalText(modelBinding),
                                .optionalReal(session.pinnedAt?.timeIntervalSince1970), .optionalText(session.folderId),
                                .optionalText(session.documentRef?.json)]
        let columns = ["title", "category", "model_id", "updated_at", "memory_enabled", "model_binding", "pinned_at", "folder_id", "document_ref"]

        if let local = sql.firstRow("SELECT updated_at FROM sessions WHERE id = ?", [.text(session.id)], { $0.real(0) }) {
            guard incoming > local else { return .skippedLocalNewer }
            let assignments = columns.map { "\($0) = ?" }.joined(separator: ", ")
            sql.write("UPDATE sessions SET \(assignments) WHERE id = ?", fields + [.text(session.id)])
            return .updated
        }
        // created_at is the only column an update never touches, and
        // remote_origin_device_id is left out so it stays NULL.
        let insertColumns = ["id", "created_at"] + columns
        let placeholders = Array(repeating: "?", count: insertColumns.count).joined(separator: ", ")
        sql.write("INSERT INTO sessions (\(insertColumns.joined(separator: ", "))) VALUES (\(placeholders))",
                  [.text(session.id), .time(session.createdAt)] + fields)
        return .inserted
    }

    /// Upsert one message with its id and original sort order.
    ///
    /// Not the append path: that re-derives sort_order from the local tail
    /// and bumps the session's updated_at, which would reorder the restored
    /// transcript and destroy the clock the session LWW relies on.
    func restore(_ message: RestoredMessage) -> ChatStore.RestoreOutcome {
        guard !Self.isRunning(message.sessionId) else { return .skippedSessionRunning }
        guard sql.sessionRowExists(message.sessionId) else { return .skippedNoParent }

        // A NULL updated_at reads as 0.
        let local = sql.firstRow("SELECT updated_at FROM messages WHERE id = ?", [.text(message.id)]) { $0.real(0) }
        let incoming = message.updatedAt.timeIntervalSince1970
        if let local, incoming <= local { return .skippedLocalNewer }

        // part_flags is computed in SQL from parts_json (?4) by the same
        // expression the backfill uses, so restored rows preview identically.
        let outcome = sql.write("""
            INSERT OR REPLACE INTO messages (id, session_id, role, parts_json, created_at, token_usage, sort_order, \
            reasoning_content, stream_interrupt_count, updated_at, part_flags, model_id, model_display_name, \
            provider_type, provider_instance_id) \
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, \(PartFlags.sqlExpression(column: "?4")), ?, ?, ?, ?)
            """, [.text(message.id), .text(message.sessionId), .text(message.role), .text(message.partsJson),
                  .time(message.createdAt), .optionalText(message.tokenUsageJson), .int(message.sortOrder),
                  .optionalText(message.reasoningContent), .int(message.streamInterruptCount), .real(incoming),
                  .optionalText(message.modelId), .optionalText(message.modelDisplayName),
                  .optionalText(message.providerType), .optionalText(message.providerInstanceId)])
        if outcome.prepared, !outcome.finished {
            logger.warning("[Restore] message insert failed id=\(message.id.prefix(8)): \(sql.lastError)")
            return .skippedNoParent
        }
        return local == nil ? .inserted : .updated
    }

    /// Markers are immutable, so presence alone decides. The write is the
    /// repository's insert rather than a second column list that would rot
    /// when the table grows; its markDirty is what §8.3 asks for.
    func restore(_ marker: CompactMarker, markDirty: DirtyMarker) -> ChatStore.RestoreOutcome {
        guard !Self.isRunning(marker.sessionId) else { return .skippedSessionRunning }
        guard sql.sessionRowExists(marker.sessionId) else { return .skippedNoParent }
        if sql.hasRow("SELECT id FROM compact_markers WHERE id = ?", [.text(marker.id)]) { return .skippedLocalNewer }
        markers.insert(marker, markDirty: markDirty)
        return .inserted
    }

    /// True while an agent loop owns the session.
    static func isRunning(_ sessionId: String) -> Bool {
        SessionActivityTracker.isActiveThreadSafe(sessionId)
    }
}
