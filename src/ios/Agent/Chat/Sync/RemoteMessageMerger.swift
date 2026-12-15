import Foundation

private let iCloudLogger = AppLogger(category: "iCloud")

/// A MessageV2 record as it arrives from a peer.
struct InboundMessage {
    let id: String
    let sessionId: String
    let role: String
    let partsJson: String
    let createdAt: Date
    let tokenUsageJson: String?
    /// The sender's sort order. A hint only; the receiver derives its own.
    let sortOrderHint: Int
    let reasoningContent: String?
    let streamInterruptCount: Int
    /// nil from older senders, which compare by `createdAt`.
    let updatedAt: Date?
    /// [T-token-attribution-snapshot] nil means the sender knows nothing of
    /// these fields, not that they are empty.
    let modelId: String?
    let modelDisplayName: String?
    let providerType: String?
    let providerInstanceId: String?

    /// The clock this record is compared on.
    var effectiveUpdatedAt: Date { updatedAt ?? createdAt }
}

/// Applies inbound messages and compact markers, plus the single-message
/// lookups the sync record builders use.
struct RemoteMessageMerger {
    let sql: SyncSQL
    let sessions: SessionRepository
    let markers: CompactMarkerRepository
    let tombstones: DeletionTombstones

    // MARK: - Messages

    func merge(_ message: InboundMessage) {
        sessions.invalidateListCache()
        // While an agent loop runs the transcript is locally authoritative and
        // changes every tool round. A record arriving now (often our own push
        // echoed back) would win LWW or shift sort orders under the running
        // loop. CloudKit re-delivers what we skip, so the session catches up
        // once the run ends [T-sync-clobbers-running-session].
        if SessionActivityTracker.isActiveThreadSafe(message.sessionId) {
            iCloudLogger.info("[iCloud] mergeRemoteMessage DEFER (session running locally): id=\(message.id.prefix(8)) sid=\(message.sessionId.prefix(8))")
            return
        }
        guard sql.sessionRowExists(message.sessionId) else { return }
        // A deleted session has no row, so this rarely fires; it keeps a stale
        // message from landing under a session that was just tombstoned.
        if tombstones.blocksSession(message.sessionId, remoteUpdatedAt: message.effectiveUpdatedAt) {
            iCloudLogger.info("[iCloud] mergeRemoteMessage SKIP (parent session recently deleted — resurrection blocked): id=\(message.id.prefix(8)) sid=\(message.sessionId.prefix(8))")
            return
        }

        let remoteUpdated = message.effectiveUpdatedAt.timeIntervalSince1970
        if let localUpdated = sql.firstRow("SELECT COALESCE(updated_at, created_at) FROM messages WHERE id = ?",
                                           [.text(message.id)], { $0.real(0) }) {
            guard remoteUpdated > localUpdated else {
                iCloudLogger.info("[iCloud] mergeRemoteMessage SKIP (local newer): id=\(message.id) localTs=\(localUpdated) remoteTs=\(remoteUpdated) delta=\(String(format: "%+.3f", localUpdated - remoteUpdated))s")
                return
            }
            iCloudLogger.info("[iCloud] mergeRemoteMessage UPDATE (remote newer): id=\(message.id) remoteTs=\(remoteUpdated) localTs=\(localUpdated)")
            overwrite(with: message)
        } else {
            insert(message)
        }

        // A cached view model of a background session would otherwise show
        // its old snapshot when reopened (T-inbound-message-cached-vm-stale).
        let sessionId = message.sessionId
        Task { @MainActor in
            ViewModelCache.shared.markStale(sessionId: sessionId)
        }
    }

    /// The attribution columns use COALESCE(?, column): an older sender binds
    /// NULL, which means "no opinion", and could still win LWW. A plain
    /// assignment would wipe attribution this device recorded. Content
    /// columns are overwritten, since for them the remote is the newer truth.
    /// sort_order is never taken from the wire.
    private func overwrite(with message: InboundMessage) {
        let snapshot = ["model_id", "model_display_name", "provider_type", "provider_instance_id"]
            .map { "\($0) = COALESCE(?, \($0))" }.joined(separator: ", ")
        sql.write("""
            UPDATE messages SET parts_json = ?, token_usage = ?, reasoning_content = ?, stream_interrupt_count = ?, \
            updated_at = ?, part_flags = ?, \(snapshot) WHERE id = ?
            """, [.text(message.partsJson), .optionalText(message.tokenUsageJson), .optionalText(message.reasoningContent),
                  .int(message.streamInterruptCount), .real(message.effectiveUpdatedAt.timeIntervalSince1970),
                  .int(PartFlags(partsJSON: message.partsJson).rawValue)]
                  + attribution(of: message) + [.text(message.id)])
    }

    private func insert(_ message: InboundMessage) {
        let sortOrder = claimSortOrder(for: message)
        iCloudLogger.info("[iCloud] mergeRemoteMessage INSERT: id=\(message.id) session=\(message.sessionId) sortOrder=\(sortOrder) (remoteHint=\(message.sortOrderHint))")
        sql.write("""
            INSERT INTO messages (id, session_id, role, parts_json, created_at, token_usage, sort_order, reasoning_content, \
            stream_interrupt_count, updated_at, part_flags, model_id, model_display_name, provider_type, provider_instance_id) \
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """, [.text(message.id), .text(message.sessionId), .text(message.role), .text(message.partsJson),
                  .time(message.createdAt), .optionalText(message.tokenUsageJson), .int(sortOrder),
                  .optionalText(message.reasoningContent), .int(message.streamInterruptCount),
                  .real(message.effectiveUpdatedAt.timeIntervalSince1970),
                  .int(PartFlags(partsJSON: message.partsJson).rawValue)]
                  + attribution(of: message))
    }

    private func attribution(of message: InboundMessage) -> [SQLArg] {
        [message.modelId, message.modelDisplayName, message.providerType, message.providerInstanceId]
            .map(SQLArg.optionalText)
    }

    /// The sort order a new message takes among the local rows, by its
    /// (created_at, id) rank, the same canonical order repairSession uses.
    /// The sender's integer is ignored: with different message counts on the
    /// two devices it would push synced rows past the local tail. Takes the
    /// slot right after the last earlier row, shifting later rows up by one
    /// when there is no gap.
    private func claimSortOrder(for message: InboundMessage) -> Int {
        let created = message.createdAt.timeIntervalSince1970
        let rank: [SQLArg] = [.text(message.sessionId), .real(created), .real(created), .text(message.id)]
        let lastBefore = sql.firstRow(
            "SELECT COALESCE(MAX(sort_order), -1) FROM messages WHERE session_id = ? AND (created_at < ? OR (created_at = ? AND id < ?))",
            rank) { $0.int(0) } ?? -1
        let firstAfter = sql.firstRow(
            "SELECT MIN(sort_order) FROM messages WHERE session_id = ? AND (created_at > ? OR (created_at = ? AND id > ?))",
            rank) { $0.isNull(0) ? nil : $0.int(0) } ?? nil

        guard let firstAfter, lastBefore + 1 >= firstAfter else { return lastBefore + 1 }
        sql.write("UPDATE messages SET sort_order = sort_order + 1 WHERE session_id = ? AND sort_order >= ?",
                  [.text(message.sessionId), .int(firstAfter)])
        return firstAfter
    }

    /// Inbound op=delete for one message. Local-only.
    func deleteLocal(messageId: String) {
        sessions.invalidateListCache()
        let removed = sql.write("DELETE FROM messages WHERE id = ?", [.text(messageId)]).changes
        if removed > 0 {
            iCloudLogger.warning("[EditSync] [iCloud] deleteLocalMessage: removed '\(messageId.prefix(8))' from local messages (inbound tombstone applied)")
        } else {
            // Normal when a peer created and deleted it while we were away
            // [T-ios-log-noise-reduction].
            iCloudLogger.debug("[EditSync] [iCloud] deleteLocalMessage: NO-OP '\(messageId.prefix(8))' — message not present locally (already gone or never arrived)")
        }
    }

    // MARK: - Compact markers

    /// Markers are immutable, so `createdAt` is their only clock: a remote
    /// copy replaces the local one only when strictly newer, which lets
    /// upgraded boundary fields reach older markers. The write goes through
    /// the repository's insert, so a merged marker is queued like a local one.
    func mergeMarker(_ marker: CompactMarker, markDirty: DirtyMarker) {
        // A marker reverted here must not come back from a late fetch.
        if tombstones.blocksRecord(type: "CompactMarker", id: marker.id, remoteUpdatedAt: marker.createdAt) {
            iCloudLogger.info("[iCloud] mergeRemoteCompactMarker SKIP (recently deleted locally): id=\(marker.id.prefix(8))")
            return
        }
        guard sql.sessionRowExists(marker.sessionId) else { return }
        if let local = markers.get(id: marker.id) {
            guard marker.createdAt > local.createdAt else {
                iCloudLogger.info("[iCloud] mergeRemoteCompactMarker SKIP (local copy is as new or newer): id=\(marker.id.prefix(8))")
                return
            }
            // The old row goes so the insert below writes every column of the remote copy.
            sql.write("DELETE FROM compact_markers WHERE id = ?", [.text(marker.id)])
            iCloudLogger.info("[iCloud] mergeRemoteCompactMarker REPLACE (remote copy is newer): id=\(marker.id.prefix(8))")
        }
        markers.insert(marker, markDirty: markDirty)
    }

    // MARK: - Lookups for the record builders

    /// `updated_at`, or `created_at` for rows from before the column; epoch 0
    /// when the message is missing.
    func updatedAt(messageId: String) -> Date {
        let stamp = sql.firstRow("SELECT COALESCE(updated_at, created_at) FROM messages WHERE id = ?",
                                 [.text(messageId)]) { $0.real(0) }
        return Date(timeIntervalSince1970: stamp ?? 0)
    }

    /// One message decoded for upload. Unknown roles read as user and
    /// undecodable parts as empty, matching the transcript loader.
    func load(messageId: String) -> RawMessage? {
        sql.firstRow("""
            SELECT id, session_id, role, parts_json, created_at, token_usage, reasoning_content, stream_interrupt_count, sort_order \
            FROM messages WHERE id = ?
            """, [.text(messageId)]) { row in
            let decoder = JSONDecoder()
            var message = RawMessage(
                id: row.text(0), sessionId: row.text(1),
                role: MessageRole(rawValue: row.text(2)) ?? .user,
                parts: (try? decoder.decode([ContentPart].self, from: Data(row.text(3).utf8))) ?? [],
                createdAt: Date(timeIntervalSince1970: row.real(4)),
                tokenUsage: row.optionalText(5).flatMap { try? decoder.decode(StoredTokenUsage.self, from: Data($0.utf8)) },
                reasoningContent: row.optionalText(6),
                streamInterruptCount: row.int(7))
            message.sortOrder = row.int(8)
            return message
        }
    }
}
