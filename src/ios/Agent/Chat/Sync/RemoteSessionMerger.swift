import Foundation

private let iCloudLogger = AppLogger(category: "iCloud")

extension ChatStore {
    /// Outcome of a Force Pull attempt.
    enum ForcePullOutcome {
        /// Cloud returned at least one record; local was wiped and replaced.
        /// `localDeleted` counts the message and marker rows removed first.
        case applied(pulledFromCloud: Int, localDeleted: Int)
        /// Cloud returned nothing; local rows are untouched and the chat view
        /// warns the user.
        case cloudEmpty
        /// The transport failed; local rows are untouched.
        case failed(String)
    }
}

/// A SessionV2 record as it arrives from a peer.
struct InboundSession {
    /// Whether the peer's record carried `folderId`. Older builds omit the key
    /// entirely, which must not be read as "ungrouped".
    enum FolderField {
        case absent
        case present(String?)
    }

    let session: ChatSession
    let deviceId: String
    let memoryEnabled: Bool
    let modelBinding: String?
    /// nil: the peer predates pin sync. Epoch 0: explicitly unpinned.
    /// Positive: pinned at that time.
    let pinnedAtRaw: Date?
    let folder: FolderField
}

/// Applies inbound sessions and folders, last writer wins on `updated_at`.
/// Nothing here marks a row dirty: the cloud already holds what arrives, and
/// queueing it back would ping-pong between devices.
struct RemoteSessionMerger {
    let sql: SyncSQL
    let sessions: SessionRepository
    let tombstones: DeletionTombstones
    let ledger: SyncDirtyLedger

    private struct LocalSession {
        let updatedAt: Double
        let pinnedAt: Double?
        let folderId: String?
    }

    // MARK: - Sessions

    func merge(_ inbound: InboundSession) {
        sessions.invalidateListCache()
        let id = inbound.session.id
        let local = sql.firstRow("SELECT updated_at, pinned_at, folder_id FROM sessions WHERE id = ?", [.text(id)]) {
            LocalSession(updatedAt: $0.real(0), pinnedAt: $0.optionalReal(1), folderId: $0.optionalText(2))
        }
        let pin = Self.mergedPin(remote: inbound.pinnedAtRaw, local: local?.pinnedAt)

        guard let local else {
            insert(inbound, pinnedAt: pin)
            return
        }
        let remoteUpdated = inbound.session.updatedAt.timeIntervalSince1970
        if remoteUpdated > local.updatedAt {
            overwrite(with: inbound, pinnedAt: pin, localUpdatedAt: local.updatedAt)
        } else {
            keepLocal(local, against: inbound, mergedPin: pin)
        }
    }

    /// Pin state has no clock of its own, so the rule is conservative: an
    /// older peer (no field) never changes it, a remote unpin never unpins a
    /// local pin (it may be stale), and between two pins the later one wins.
    static func mergedPin(remote: Date?, local: Double?) -> Double? {
        guard let remote else { return local }
        let remotePin = remote.timeIntervalSince1970
        guard remotePin > 0 else { return local }
        return max(remotePin, local ?? remotePin)
    }

    private func insert(_ inbound: InboundSession, pinnedAt: Double?) {
        let s = inbound.session
        let remoteUpdated = s.updatedAt.timeIntervalSince1970
        // A record that is not newer than our own deletion of it is the
        // deleted session echoing back from fetchRecentV2; a later re-create of
        // the same id still goes through.
        if tombstones.blocksSession(s.id, remoteUpdatedAt: Date(timeIntervalSince1970: remoteUpdated)) {
            iCloudLogger.info("[iCloud] mergeRemoteSession SKIP (recently deleted locally — resurrection blocked): id=\(s.id) remoteTs=\(remoteUpdated)")
            return
        }
        iCloudLogger.info("[iCloud] mergeRemoteSession INSERT: id=\(s.id) title=\(s.title ?? "nil") from=\(inbound.deviceId)")
        // A folder_id for a folder that hasn't arrived yet is fine: the list
        // shows the session ungrouped until the FolderV2 record lands.
        var folderId: String?
        if case .present(let remoteFolder) = inbound.folder { folderId = remoteFolder }
        sql.write("""
            INSERT INTO sessions (id, title, category, model_id, created_at, updated_at, remote_origin_device_id, \
            memory_enabled, model_binding, pinned_at, folder_id, document_ref) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """, [.text(s.id), .optionalText(s.title), .optionalText(s.category), .text(s.modelId),
                  .time(s.createdAt), .real(remoteUpdated), .text(inbound.deviceId), .flag(inbound.memoryEnabled),
                  .optionalText(inbound.modelBinding), .optionalReal(pinnedAt), .optionalText(folderId),
                  .optionalText(s.documentRef?.json)])
        // `.sessionDidCreate` reloads the home list without the update
        // debounce (T-inbound-session-no-refresh).
        NotificationCenter.default.post(name: .sessionDidCreate, object: s.id)
    }

    private func overwrite(with inbound: InboundSession, pinnedAt: Double?, localUpdatedAt: Double) {
        let s = inbound.session
        let remoteUpdated = s.updatedAt.timeIntervalSince1970
        iCloudLogger.info("[iCloud] mergeRemoteSession UPDATE (remote newer): id=\(s.id) remoteTs=\(remoteUpdated) localTs=\(localUpdatedAt)")
        var columns = ["title", "category", "updated_at", "memory_enabled", "model_binding", "pinned_at"]
        var values: [SQLArg] = [.optionalText(s.title), .optionalText(s.category), .real(remoteUpdated),
                                .flag(inbound.memoryEnabled), .optionalText(inbound.modelBinding), .optionalReal(pinnedAt)]
        // folder_id rides the session's LWW, but only when the peer sent it.
        if case .present(let remoteFolder) = inbound.folder {
            columns.append("folder_id")
            values.append(.optionalText(remoteFolder))
        }
        // document_ref only when the peer sent one: older builds omit it, and a
        // chat never stops belonging to its document.
        if let ref = s.documentRef {
            columns.append("document_ref")
            values.append(.text(ref.json))
        }
        let assignments = columns.map { "\($0) = ?" }.joined(separator: ", ")
        sql.write("UPDATE sessions SET \(assignments) WHERE id = ?", values + [.text(s.id)])
        // The home list only refreshes on this notification
        // (T-inbound-session-no-refresh).
        NotificationCenter.default.post(name: .sessionDidUpdate, object: s.id)
    }

    /// Local is newer or equal, so the record's fields lose, but two fields
    /// that change without bumping `updated_at` still get a sub-merge.
    private func keepLocal(_ local: LocalSession, against inbound: InboundSession, mergedPin: Double?) {
        let s = inbound.session
        let remoteUpdated = s.updatedAt.timeIntervalSince1970
        let delta = local.updatedAt - remoteUpdated
        iCloudLogger.info("[iCloud] mergeRemoteSession SKIP (local newer): id=\(s.id) localTs=\(local.updatedAt) remoteTs=\(remoteUpdated) delta=\(String(format: "%+.3f", delta))s from=\(inbound.deviceId)")

        // Filing a session doesn't bump updated_at (it must not resort the
        // list), so a peer's folder move always lands here. Without a
        // per-field clock the only safe adoption is into an unfiled session;
        // a bare "move out of folder" therefore doesn't propagate, while a
        // dissolve still does through its FolderV2 tombstone.
        if local.folderId == nil, case .present(let remoteFolder?) = inbound.folder {
            sql.write("UPDATE sessions SET folder_id = ? WHERE id = ? AND folder_id IS NULL",
                      [.text(remoteFolder), .text(s.id)])
            iCloudLogger.info("[iCloud] mergeRemoteSession folder sub-merge: id=\(s.id.prefix(8)) -> folder \(remoteFolder.prefix(8))")
            NotificationCenter.default.post(name: .sessionDidUpdate, object: s.id)
        }
        if inbound.pinnedAtRaw != nil, mergedPin != local.pinnedAt {
            sql.write("UPDATE sessions SET pinned_at = ? WHERE id = ?", [.optionalReal(mergedPin), .text(s.id)])
        }
    }

    // MARK: - Folders

    /// Inbound FolderV2 upsert; an equal or newer local row wins.
    func mergeFolder(_ folder: ChatFolder) {
        let remoteUpdated = folder.updatedAt.timeIntervalSince1970
        let localUpdated = sql.firstRow("SELECT updated_at FROM folders WHERE id = ?", [.text(folder.id)]) { $0.real(0) }
        if let localUpdated, localUpdated >= remoteUpdated {
            iCloudLogger.info("[iCloud] applyRemoteFolder SKIP (local newer/equal): id=\(folder.id.prefix(8))")
            return
        }
        sessions.invalidateListCache()
        // created_at is set once, by whichever device's row came first.
        let replaced = ["name", "icon", "color", "origin", "sort_index", "pinned_at", "description", "updated_at"]
            .map { "\($0) = excluded.\($0)" }.joined(separator: ", ")
        sql.write("""
            INSERT INTO folders (id, name, icon, color, origin, sort_index, pinned_at, description, created_at, updated_at) \
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?) ON CONFLICT(id) DO UPDATE SET \(replaced)
            """, [.text(folder.id), .text(folder.name), .optionalText(folder.icon), .optionalText(folder.color),
                  .text(folder.origin), .int(folder.sortIndex), .optionalReal(folder.pinnedAt?.timeIntervalSince1970),
                  .optionalText(folder.desc), .time(folder.createdAt), .real(remoteUpdated)])
        iCloudLogger.info("[iCloud] applyRemoteFolder APPLIED: id=\(folder.id.prefix(8)) name=\(folder.name)")
    }

    /// Inbound FolderV2 tombstone: members become ungrouped, the folder row
    /// goes, and a record tombstone stops a late fetch from bringing it back.
    /// Never deletes a session.
    func mergeFolderDeletion(id: String) {
        sessions.invalidateListCache()
        sql.write("UPDATE sessions SET folder_id = NULL WHERE folder_id = ?", [.text(id)])
        sql.write("DELETE FROM folders WHERE id = ?", [.text(id)])
        tombstones.recordRecord(type: "Folder", id: id, deletedAt: Date())
        iCloudLogger.info("[iCloud] applyRemoteFolderDeletion: id=\(id.prefix(8))")
    }

    // MARK: - Reconciliation

    /// Every local session id (full-fetch reconciliation, backup export).
    func allSessionIds() -> [String] {
        sql.rows("SELECT id FROM sessions") { $0.optionalText(0) }.compactMap { $0 }
    }

    /// Force Pull's local half: drop the session's messages and markers and
    /// forget their queued and pushed state, so the cloud copy replays as
    /// fresh. The record names use the caller type names, as they always have.
    func discardTranscriptForReplay(sessionId: String) -> (messages: Int, markers: Int, deletedRows: Int) {
        let messageIds = sql.messageIds(inSession: sessionId)
        let markerIds = sql.markerIds(inSession: sessionId)
        let deleted = ["messages", "compact_markers"].reduce(0) { total, table in
            total + max(sql.write("DELETE FROM \(table) WHERE session_id = ?", [.text(sessionId)]).changes, 0)
        }
        let names = messageIds.map { "Message:\($0)" } + markerIds.map { "CompactMarker:\($0)" } + ["Session:\(sessionId)"]
        names.forEach(ledger.clear(recordName:))
        ledger.forgetPushed(names)
        return (messageIds.count, markerIds.count, deleted)
    }
}
