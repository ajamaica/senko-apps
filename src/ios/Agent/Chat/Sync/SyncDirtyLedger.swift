import Foundation

private let iCloudLogger = AppLogger(category: "iCloud")

extension ChatStore {
    /// One queued upload or delete from `sync_dirty_records`.
    struct DirtyRecord {
        let recordType: String
        let recordId: String
        let zoneName: String
        let operation: String
    }
}

/// Asks SyncCore for one debounced send, when sync v2 is on.
enum SyncSendRequest {
    static func post() {
        guard #available(iOS 17.0, *) else { return }
        Task { @MainActor in
            if SyncV2Bootstrap.isEnabled {
                SyncCore.shared.scheduleSend()
            }
        }
    }
}

/// The outbound sync queue: `sync_dirty_records` (what still has to go up),
/// `sync_pushed_records` (what CloudKit confirmed), and the in-memory send
/// state around them.
///
/// Rows are written the moment something changes, so a crash never loses a
/// pending upload. What can be held back is the *send*: while an agent loop
/// streams, `sendDeferred` is on, touched sessions are remembered, and
/// `flush()` scans their files and asks for one send at the end.
///
/// Priority 0 is user-driven work; priority 1 is the re-upload backlog, which
/// always drains after it.
final class SyncDirtyLedger {
    private let sql: SyncSQL
    private let tombstones: DeletionTombstones

    /// Zone the rows are written for. Empty until SyncV2Bootstrap starts
    /// sync; while empty nothing is queued at all.
    var zoneName = ""
    /// When on, writes still land in the table but no send is requested.
    var sendDeferred = false
    /// Sessions written to while sends were deferred.
    private var touchedSessionIds = Set<String>()

    var isTracking: Bool { !zoneName.isEmpty }

    init(sql: SyncSQL, tombstones: DeletionTombstones) {
        self.sql = sql
        self.tombstones = tombstones
    }

    // MARK: - Writing rows

    /// Queue `id` of caller type `type` (legacy or v2 name) for upload.
    func mark(type: String, id: String, operation: String = "upsert", priority: Int = 0) {
        // Senko-managed skills are reinstalled on every device and never sync.
        if type == "Skill", SkillStore.isSenkoManaged(id) { return }
        // The two real skips are logged with their reason: "I changed X and
        // nothing synced" is otherwise indistinguishable from "code not reached".
        guard isTracking else {
            traceSkip(type, id, operation, reason: "zoneEmpty(syncNotInitialized)")
            return
        }
        // The user's per-category upload switches. SyncDevice always passes.
        guard UploadPolicy.allowsRecordType(type) else {
            traceSkip(type, id, operation, reason: "uploadPolicyDisabled(user-toggled-off-in-Settings)")
            return
        }
        if operation == "delete", SyncRecordTypes.tombstonedOnDelete.contains(type) {
            tombstones.recordRecord(type: type, id: id, deletedAt: Date())
        }
        if priority == 0 {
            // Per-record trace at DEBUG only [T-ios-log-noise-reduction];
            // backlog rows are too many to trace at all.
            iCloudLogger.debug("[iCloudTrace] markDirty type=\(type) id=\(id.prefix(20)) op=\(operation)")
        }

        let storedType = SyncRecordTypes.storedName(for: type)
        let outcome = sql.write("""
            INSERT OR REPLACE INTO sync_dirty_records (record_type, record_id, zone_name, operation, priority, created_at) \
            VALUES (?, ?, ?, ?, ?, ?)
            """, [.text(storedType), .text(id), .text(zoneName), .text(operation), .int(priority),
                  .real(Date().timeIntervalSince1970)])
        if type.hasPrefix("Memory") || type == "SoulV2" {
            // T-memory-row-vanish: these rows once logged as marked but never
            // showed up in the table; keep the SQLite result codes on record.
            iCloudLogger.info("[iCloudTrace] markDirty SQL type=\(storedType) id=\(id.prefix(20)) prepareRC=\(outcome.prepareCode) stepRC=\(outcome.stepCode) changes=\(outcome.changes) errmsg=\(sql.lastError)")
        }
        if !sendDeferred {
            SyncSendRequest.post()
        }
    }

    private func traceSkip(_ type: String, _ id: String, _ operation: String, reason: String) {
        iCloudLogger.info("[iCloudTrace] markDirty SKIP type=\(type) id=\(id.prefix(20)) op=\(operation) reason=\(reason)")
    }

    /// Queue a session and everything under it: messages, compact markers
    /// and its uploadable files.
    func markSessionTree(_ sessionId: String, priority: Int) -> (records: Int, files: Int) {
        mark(type: "Session", id: sessionId, priority: priority)
        let messages = sql.messageIds(inSession: sessionId)
        messages.forEach { mark(type: "Message", id: $0, priority: priority) }
        let markers = sql.markerIds(inSession: sessionId)
        markers.forEach { mark(type: "CompactMarker", id: $0, priority: priority) }
        let files = markFiles(ofSession: sessionId, priority: priority)
        return (1 + messages.count + markers.count + files, files)
    }

    /// Queue every uploadable file of a session. Returns how many.
    @discardableResult
    func markFiles(ofSession sessionId: String, priority: Int = 0) -> Int {
        let paths = SessionFileScan.uploadablePaths(sessionId: sessionId)
        for path in paths {
            mark(type: "SessionFile", id: "\(sessionId):\(path)", priority: priority)
        }
        return paths.count
    }

    // MARK: - Deferred sends

    func noteTouched(_ sessionIds: Set<String>) {
        touchedSessionIds.formUnion(sessionIds)
    }

    func forgetTouchedSessions() {
        touchedSessionIds.removeAll()
    }

    /// End the deferral: queue the touched sessions' files, then request one send.
    func flush() {
        sendDeferred = false
        let started = CFAbsoluteTimeGetCurrent()
        let sessions = touchedSessionIds
        touchedSessionIds.removeAll()
        let files = sessions.reduce(0) { $0 + markFiles(ofSession: $1) }
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - started) * 1000
        iCloudLogger.info("[iCloud] flushPendingSyncDirty: \(sessions.count) sessions, \(files) files — scanFiles=\(String(format: "%.0f", elapsedMs))ms")
        SyncSendRequest.post()
    }

    // MARK: - Reading the queue

    /// Rows sort parents before children, so a peer never sees a message
    /// before its session.
    private static let parentFirstRank =
        "CASE WHEN record_type IN ('Session', 'SessionV2') THEN 0 WHEN record_type IN ('Message', 'MessageV2') THEN 1 ELSE 2 END"

    /// Compute this on every read: a category can change while rows remain
    /// queued. The send page and drain count must agree about eligible work.
    private var enabledUploadableSQLList: String {
        SyncSQL.quotedList(SyncRecordTypes.uploadable.filter { UploadPolicy.allowsRecordType($0) })
    }

    /// The next page to send: user work before backlog, parents before
    /// children, and newest first inside each group, so what the user just
    /// touched goes up while the backlog drains behind it.
    func nextBatch(uploadableOnly: Bool) -> [ChatStore.DirtyRecord] {
        // Filter before LIMIT so disabled parents cannot fill every page and
        // starve enabled categories. Their rows remain intact for re-enabling.
        let filter = uploadableOnly ? " WHERE record_type IN (\(enabledUploadableSQLList))" : ""
        let query = "SELECT record_type, record_id, zone_name, operation FROM sync_dirty_records" + filter
            + " ORDER BY priority ASC, \(Self.parentFirstRank), created_at DESC LIMIT 100"
        return sql.rows(query) { row in
            ChatStore.DirtyRecord(recordType: row.text(0), recordId: row.text(1),
                                  zoneName: row.text(2), operation: row.text(3))
        }
    }

    /// Currently enabled, uploadable rows split by priority. Disabled rows
    /// stay queued but must not hold a migration's drain wait open.
    func uploadableCountsByPriority() -> (newCount: Int, migrationCount: Int) {
        var split = (newCount: 0, migrationCount: 0)
        sql.forEachRow("SELECT priority, COUNT(*) FROM sync_dirty_records WHERE record_type IN (\(enabledUploadableSQLList)) GROUP BY priority") { row in
            if row.int(0) == 0 {
                split.newCount = row.int(1)
            } else {
                split.migrationCount += row.int(1)
            }
        }
        return split
    }

    /// Whether an upsert of `id` (caller or stored type name) is still queued.
    /// Inbound merges use it so a pending local edit isn't overwritten before
    /// it goes up.
    func hasPendingUpsert(type: String, id: String) -> Bool {
        sql.firstRow("SELECT 1 FROM sync_dirty_records WHERE record_type = ? AND record_id = ? AND operation != 'delete' LIMIT 1",
                     [.text(SyncRecordTypes.storedName(for: type)), .text(id)]) { _ in true } ?? false
    }

    func countsByType() -> (total: Int, byType: [String: Int]) {
        var byType: [String: Int] = [:]
        sql.forEachRow("SELECT record_type, COUNT(*) FROM sync_dirty_records GROUP BY record_type") { row in
            byType[row.text(0)] = row.int(1)
        }
        return (byType.values.reduce(0, +), byType)
    }

    // MARK: - Removing rows

    /// Drop the row for `"<storedType>:<id>"`.
    func clear(recordName: String) {
        guard let name = SyncRecordTypes.splitRecordName(recordName) else { return }
        sql.write("DELETE FROM sync_dirty_records WHERE record_type = ? AND record_id = ?",
                  [.text(name.type), .text(name.id)])
    }

    /// Cancel Migration: drop the backlog, keep the user's own writes.
    func dropBacklog() -> Int {
        let removed = max(sql.write("DELETE FROM sync_dirty_records WHERE priority = 1").changes, 0)
        iCloudLogger.info("[iCloud] clearMigrationBacklog: dropped \(removed) priority=1 rows")
        return removed
    }

    // MARK: - Pushed ledger

    /// Record names CloudKit confirmed. Feeds the migration UI's "unique
    /// records pushed", which re-marking on relaunch would otherwise inflate.
    func recordPushed(_ recordNames: [String]) {
        guard !recordNames.isEmpty else { return }
        // All or nothing: without a transaction the rows are not written one by one either.
        guard sql.connection.exec("BEGIN TRANSACTION") else {
            iCloudLogger.warning("[iCloud] recordPushed: could not begin a transaction; \(recordNames.count) names not recorded")
            return
        }
        sql.writeEach("INSERT OR IGNORE INTO sync_pushed_records (record_name) VALUES (?)",
                      recordNames.map { [.text($0)] })
        // A commit that failed leaves the transaction open, which would swallow every later write.
        if !sql.connection.exec("COMMIT") {
            sql.connection.exec("ROLLBACK")
            iCloudLogger.warning("[iCloud] recordPushed: commit failed; \(recordNames.count) names not recorded")
        }
    }

    func forgetPushed(_ recordNames: [String]) {
        sql.writeEach("DELETE FROM sync_pushed_records WHERE record_name = ?", recordNames.map { [.text($0)] })
    }

    func pushedCount() -> Int {
        Int(sql.integer("SELECT COUNT(*) FROM sync_pushed_records"))
    }

    /// Wipe the pushed ledger (reset migration progress only). Returns how
    /// many names it held.
    func clearPushed() -> Int {
        let held = pushedCount()
        sql.connection.exec("DELETE FROM sync_pushed_records")
        iCloudLogger.info("[iCloud] clearAllPushedRecords: removed \(held) rows")
        return held
    }

    /// Queue every pushed record again as backlog, for the move to the
    /// senko-* zones. Rows already queued (a pending delete too) win; types
    /// the user stopped uploading are left out. Nil before sync starts.
    func requeuePushed() -> Int? {
        guard isTracking else { return nil }
        let allowed = SyncRecordTypes.uploadable.filter(UploadPolicy.allowsRecordType)
        guard !allowed.isEmpty else { return 0 }
        let typePart = "substr(record_name, 1, instr(record_name, ':') - 1)"
        let idPart = "substr(record_name, instr(record_name, ':') + 1)"
        let statement = "INSERT OR IGNORE INTO sync_dirty_records (record_type, record_id, zone_name, operation, priority, created_at) "
            + "SELECT \(typePart), \(idPart), ?, 'upsert', 1, ? FROM sync_pushed_records "
            + "WHERE instr(record_name, ':') > 1 AND \(typePart) IN (\(SyncSQL.quotedList(allowed)))"
        let outcome = sql.write(statement, [.text(zoneName), .real(Date().timeIntervalSince1970)])
        guard outcome.prepared else {
            iCloudLogger.error("[iCloud] requeuePushedRecordsForUpload prepare failed: \(sql.lastError)")
            return 0
        }
        guard outcome.finished else {
            iCloudLogger.error("[iCloud] requeuePushedRecordsForUpload failed: \(sql.lastError)")
            return 0
        }
        iCloudLogger.info("[iCloud] requeuePushedRecordsForUpload queued=\(outcome.changes)")
        return outcome.changes
    }
}

// MARK: - Re-upload backlog

/// Staging for a full re-upload ("Delete iCloud Data", first migration).
///
/// Phase A queues the provider/env singletons and the 100 most recently
/// updated sessions at once. Phase B pages through older sessions 100 at a
/// time behind a cursor in UserDefaults, so a cold launch resumes where the
/// last pass stopped. Re-marking all history on every launch once kept the
/// CPU above 90% (89k files, 290k inserts per launch).
extension SyncDirtyLedger {
    enum BacklogKey {
        static let initialMarked = "cloudSync.v2.initialBacklogMarked"
        static let cursor = "cloudSync.v2.backlogScanCursorAt"
        static let canceled = "cloudSync.v2.backlogScanCanceled"
        static let extraSessionFiles = "cloudSync.v2.estimatedExtraSessionFiles"
    }

    static let backlogPriority = 1
    static let backlogWindow = 100

    /// What one Phase B step did.
    enum HistoricalStep {
        case canceled
        /// The cursor was already at 0.
        case drained
        /// No session older than the cursor; the cursor is now 0.
        case finished
        case staged(sessions: Int, cursor: Double)
    }

    private static let sessionHasMessages = "EXISTS (SELECT 1 FROM messages m WHERE m.session_id = sessions.id)"

    /// Phase A. Sets the Phase B cursor to the oldest session it staged.
    func stageInitialBacklog() {
        let priority = Self.backlogPriority
        mark(type: "ProviderConfig", id: "provider-config", priority: priority)
        mark(type: "EnvVar", id: "env-vars", priority: priority)
        // Skills live in SkillStore's own database and are staged there.

        let recent = sql.strings("SELECT id FROM sessions WHERE \(Self.sessionHasMessages) ORDER BY updated_at DESC LIMIT \(Self.backlogWindow)")
        recent.forEach(stageForReupload)
        iCloudLogger.info("[iCloud] markAllLocalForReupload Phase A: staged \(recent.count) recent sessions + singletons (priority=\(priority))")

        let oldestStaged = recent.last.flatMap { id in
            sql.firstRow("SELECT updated_at FROM sessions WHERE id = ?", [.text(id)]) { $0.real(0) }
        }
        UserDefaults.standard.set(oldestStaged ?? Date().timeIntervalSince1970, forKey: BacklogKey.cursor)
        UserDefaults.standard.set(true, forKey: BacklogKey.initialMarked)
    }

    /// Phase B, one window.
    func stageNextHistoricalWindow() -> HistoricalStep {
        let defaults = UserDefaults.standard
        // Cancel Migration sets this; without it the scan would re-stage the
        // rows clearMigrationBacklog just removed.
        if defaults.bool(forKey: BacklogKey.canceled) { return .canceled }
        let cursor = defaults.double(forKey: BacklogKey.cursor)
        guard cursor > 0 else { return .drained }

        let window = sql.rows(
            "SELECT id, updated_at FROM sessions WHERE updated_at < ? AND \(Self.sessionHasMessages) ORDER BY updated_at DESC LIMIT \(Self.backlogWindow)",
            [.real(cursor)]) { (id: $0.text(0), updatedAt: $0.real(1)) }
        guard let oldest = window.last else {
            defaults.set(0.0, forKey: BacklogKey.cursor)
            return .finished
        }
        window.forEach { stageForReupload($0.id) }
        defaults.set(oldest.updatedAt, forKey: BacklogKey.cursor)
        return .staged(sessions: window.count, cursor: oldest.updatedAt)
    }

    /// Queue one session tree as backlog. Found files grow the migration
    /// UI's running estimate, since Phase B discovers them as it goes.
    private func stageForReupload(_ sessionId: String) {
        let files = markSessionTree(sessionId, priority: Self.backlogPriority).files
        guard files > 0 else { return }
        let defaults = UserDefaults.standard
        defaults.set(defaults.integer(forKey: BacklogKey.extraSessionFiles) + files, forKey: BacklogKey.extraSessionFiles)
    }

    /// Denominator for the migration progress UI: non-empty sessions,
    /// messages, markers and the two singletons. Files are added as Phase B
    /// finds them; SkillStore and EnvVarStore add their own counts.
    func backlogBaseline() -> (sessions: Int, messages: Int, compactMarkers: Int, singletons: Int) {
        (sessions: Int(sql.integer("SELECT COUNT(*) FROM sessions WHERE \(Self.sessionHasMessages)")),
         messages: Int(sql.integer("SELECT COUNT(*) FROM messages")),
         compactMarkers: Int(sql.integer("SELECT COUNT(*) FROM compact_markers")),
         singletons: 2)
    }
}
