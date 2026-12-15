import Foundation
import UIKit

private let persistenceLogger = AppLogger(category: "ChatStore")

/// Serial ownership of the connection and the Senko repositories that use it.
actor ChatStore {
    static let shared = ChatStore()
    let senkoBaseURL: URL
    private let connection: SQLiteConnection
    private let schema: ChatSchemaMigrator
    private let sessions: SessionRepository
    private let folders: FolderRepository
    private let messages: MessageRepository
    private let markers: CompactMarkerRepository
    private let media: SessionMediaStore
    private let search: ChatSearchIndex
    private let repair: SessionRepairer
    private let usage: UsageStatsQuery
    private let sql: SyncSQL
    private let tombstones: DeletionTombstones
    private let ledger: SyncDirtyLedger
    private let inboundSessions: RemoteSessionMerger
    private let inboundMessages: RemoteMessageMerger
    private let restorer: ChatBackupRestorer
    private let devices: SyncDeviceRegistry
    private let estimates: SyncSizeEstimator
    private let eraser: LocalDataEraser

    init() {
        self.init(baseURL: FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SenkoChat", isDirectory: true), observeRecovery: true)
    }

    init(baseURL: URL) { self.init(baseURL: baseURL, observeRecovery: false) }

    private init(baseURL: URL, observeRecovery: Bool) {
        let root = baseURL.appendingPathComponent("senko", isDirectory: true)
        try? FileManager.default.createDirectory(at: baseURL, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let connection = SQLiteConnection(url: LegacyStorageMigration.chatDatabase(in: baseURL))
        let sql = SyncSQL(connection: connection)
        let sessions = SessionRepository(connection: connection)
        let markers = CompactMarkerRepository(connection: connection)
        let tombstones = DeletionTombstones(sql: sql)
        let ledger = SyncDirtyLedger(sql: sql, tombstones: tombstones)
        let schema = ChatSchemaMigrator(connection: connection)
        self.senkoBaseURL = root
        self.connection = connection
        self.schema = schema
        self.sql = sql
        self.sessions = sessions
        self.markers = markers
        self.tombstones = tombstones
        self.ledger = ledger
        self.folders = FolderRepository(connection: connection, sessions: sessions)
        self.messages = MessageRepository(connection: connection, sessions: sessions)
        self.media = SessionMediaStore(baseURL: root)
        self.search = ChatSearchIndex(connection: connection)
        self.repair = SessionRepairer(connection: connection, sessions: sessions)
        self.usage = UsageStatsQuery(connection: connection)
        self.inboundSessions = RemoteSessionMerger(sql: sql, sessions: sessions, tombstones: tombstones, ledger: ledger)
        self.inboundMessages = RemoteMessageMerger(sql: sql, sessions: sessions, markers: markers, tombstones: tombstones)
        self.restorer = ChatBackupRestorer(sql: sql, sessions: sessions, markers: markers)
        self.devices = SyncDeviceRegistry(sql: sql, ledger: ledger)
        self.estimates = SyncSizeEstimator(sql: sql)
        self.eraser = LocalDataEraser(sql: sql, mediaBase: root)
        connection.open()
        schema.migrate()
        if observeRecovery, !connection.isUsable() {
            connection.isDegraded = true
            for notification in [UIApplication.protectedDataDidBecomeAvailableNotification, UIApplication.didBecomeActiveNotification] {
                _ = NotificationCenter.default.addObserver(forName: notification, object: nil, queue: nil) { _ in
                    Task { await ChatStore.shared.reopenIfDegraded() }
                }
            }
        }
    }

    private var dirty: DirtyMarker { { [ledger] type, id, operation in ledger.mark(type: type, id: id, operation: operation) } }

    func reopenIfDegraded() {
        guard connection.isDegraded else { return }
        reloadDatabase()
        guard connection.isUsable() else { return }
        connection.isDegraded = false
        sessions.invalidateListCache()
    }

    func reloadDatabase() { connection.close(); connection.open(); schema.migrate() }

    static let partFlagHasText = PartFlags.hasText.rawValue
    static let partFlagHasToolUse = PartFlags.hasToolUse.rawValue
    var syncZoneName: String { ledger.zoneName }
    var syncSendDeferred: Bool { ledger.sendDeferred }

    func invalidateSessionListCache() { sessions.invalidateListCache() }

    func closeDatabase() { connection.close() }

    @discardableResult
    /// One actor call, so the row never exists without its document ref.
    func createSession(modelId: String, title: String? = nil, source: String? = nil, documentRef: DocumentRef? = nil) -> ChatSession {
        var session = sessions.create(modelId: modelId, title: title, source: source)
        if let documentRef {
            sessions.setDocumentRef(documentRef, for: session.id)
            session.documentRef = documentRef
        }
        return session
    }

    static func partFlags(for parts: [ContentPart]) -> Int { PartFlags(parts: parts).rawValue }

    static func partFlags(fromPartsJSON json: String) -> Int { PartFlags(partsJSON: json).rawValue }

    static func partFlagsSQLExpr(_ col: String) -> String { PartFlags.sqlExpression(column: col) }

    func sessionCount() -> Int { sessions.count() }

    func listSessions() -> [ChatSession] { sessions.list() }

    func searchSessions(query: String) -> [SearchResult] { search.searchSessions(query: query) }

    func querySessionsMeta(sessionIds: [String]? = nil, keywords: [String]? = nil, limit: Int = 100, startDate: Date? = nil, endDate: Date? = nil) -> [SessionMeta] { search.querySessionsMeta(sessionIds: sessionIds, keywords: keywords, limit: limit, startDate: startDate, endDate: endDate) }

    func searchMessages(sessionIds: [String]? = nil, keywords: [String], limit: Int = 50, startDate: Date? = nil, endDate: Date? = nil) -> [(sessionId: String, sessionTitle: String?, messageId: String, role: String, createdAt: Date, snippet: String)] { search.searchMessages(sessionIds: sessionIds, keywords: keywords, limit: limit, startDate: startDate, endDate: endDate) }

    func loadMessagePage(sessionId: String, offset: Int = 0, limit: Int = 20, maxChars: Int = 1000, startDate: Date? = nil, endDate: Date? = nil) -> [(messageId: String, role: String, createdAt: Date, text: String, truncated: Bool)] { search.loadMessagePage(sessionId: sessionId, offset: offset, limit: limit, maxChars: maxChars, startDate: startDate, endDate: endDate) }

    func messageCount(sessionId: String, startDate: Date? = nil, endDate: Date? = nil) -> Int { search.messageCount(sessionId: sessionId, startDate: startDate, endDate: endDate) }

    func getSession(_ id: String) -> ChatSession? { sessions.get(id) }

    /// `SessionRepository.documentKind`: throws on a read error (callers fail closed).
    func documentKind(sessionId: String) throws -> String? { try sessions.documentKind(sessionId) }

    func updateSessionModelId(_ id: String, modelId: String) { sessions.updateModelId(id, modelId: modelId) }

    func listFolders() -> [ChatFolder] { folders.list() }

    func sessionIdsInFolder(_ folderId: String) -> [String] { folders.sessionIds(inFolder: folderId) }

    func setFolder(_ folderId: String?, forSessions sessionIds: [String]) { folders.setFolder(folderId, forSessions: sessionIds, markDirty: dirty) }

    func findFolderByName(_ name: String) -> ChatFolder? { folders.find(named: name) }

    func folderLastActivity() -> [String: Date] { folders.lastActivity() }

    func applyRemoteFolder(_ f: ChatFolder) { inboundSessions.mergeFolder(f) }

    func applyRemoteFolderDeletion(id: String) { inboundSessions.mergeFolderDeletion(id: id) }

    func getFolder(_ id: String) -> ChatFolder? { folders.get(id) }

    func getMemoryEnabled(sessionId: String) -> Bool { sessions.memoryEnabled(sessionId: sessionId) }

    func setMemoryEnabled(sessionId: String, enabled: Bool) { sessions.setMemoryEnabled(sessionId: sessionId, enabled: enabled) }

    nonisolated static func localConversationDirectory(base: URL, id: String) throws -> URL { try LocalDataEraser.conversationDirectory(base: base, id: id) }

    func sessionExists(id: String) -> Bool { sessions.exists(id: id) }

    func markSessionFileForCloudDeletion(sessionId: String, relPath: String) { tombstones.queueCloudDeletion(ofFile: relPath, inSession: sessionId, ledger: ledger) }

    func appendMessage(_ message: RawMessage) { appendMessages([message]) }

    func sessionWriteStats(sessionId: String) -> (count: Int, maxSortOrder: Int) { messages.writeStats(sessionId: sessionId) }

    func loadMessages(sessionId: String) -> [RawMessage] { messages.load(sessionId: sessionId) }

    func interruptedSessionsWithTailDate() -> [String: Date] { messages.interruptedSessionsWithTailDate() }

    static func isInterruptedTail(role: MessageRole, parts: [ContentPart]) -> Bool { RawMessage.isInterruptedTail(role: role, parts: parts) }

    func deleteMessages(sessionId: String) { messages.deleteAll(sessionId: sessionId, markDirty: dirty) }

    func updateMessageParts(messageId: String, parts: [ContentPart]) { messages.updateParts(messageId: messageId, parts: parts, markDirty: dirty) }

    func deleteMessagesAfter(sessionId: String, keepCount: Int) { messages.deleteAfter(sessionId: sessionId, keepCount: keepCount, markDirty: dirty) }

    @discardableResult
    func updateMessageErrorInfo(messageId: String, errorInfo: String?) -> Bool { messages.updateErrorInfo(messageId: messageId, errorInfo: errorInfo) }

    func pruneOldMessages(sessionId: String) { messages.prune(sessionId: sessionId) }

    func saveMedia( data: Data, mimeType: String, sessionId: String, originalFileName: String? = nil, subdir: String = "attachments", linuxPath: String? = nil ) -> MediaRef? { media.save(data: data, mimeType: mimeType, sessionId: sessionId, originalFileName: originalFileName, subdir: subdir, linuxPath: linuxPath, markDirty: dirty) }

    func deleteSessionMedia(_ sessionId: String) { media.deleteAll(sessionId: sessionId) }

    func mediaFileURLResolver() -> (MediaRef) -> URL { media.fileURLResolver() }

    static func fileExtension(for mimeType: String) -> String { SessionMediaStore.fileExtension(for: mimeType) }

    func insertCompactMarker(_ marker: CompactMarker) { markers.insert(marker, markDirty: dirty) }

    func updateCompactMarker(_ marker: CompactMarker) { markers.update(marker, markDirty: dirty) }

    func getCompactMarker(id: String) -> CompactMarker? { markers.get(id: id) }

    func mergeRemoteCompactMarker(_ marker: CompactMarker) { inboundMessages.mergeMarker(marker, markDirty: dirty) }

    func setSessionDocumentRef(_ ref: DocumentRef?, for sessionId: String) { sessions.setDocumentRef(ref, for: sessionId) }

    func newestSession(for ref: DocumentRef) -> ChatSession? { sessions.newestSession(for: ref) }

    func getSessionExtras(_ sessionId: String) -> (memoryEnabled: Bool, modelBinding: String?) { sessions.extras(sessionId) }

    func latestCompactMarker(sessionId: String) -> CompactMarker? { markers.latest(sessionId: sessionId) }

    func recordDeletedSessionTombstone(_ sessionId: String, at: Date = Date()) { tombstones.recordSession(sessionId, deletedAt: at) }

    func deletedSessionTombstone(_ sessionId: String) -> Date? { tombstones.sessionDeletedAt(sessionId) }

    func isResurrectionOfDeleted(_ sessionId: String, remoteUpdatedAt: Date) -> Bool { tombstones.blocksSession(sessionId, remoteUpdatedAt: remoteUpdatedAt) }

    func recordDeletedRecordTombstone(type: String, id: String, at: Date = Date()) { tombstones.recordRecord(type: type, id: id, deletedAt: at) }

    func isRecentlyDeletedRecord(type: String, id: String, remoteUpdatedAt: Date) -> Bool { tombstones.blocksRecord(type: type, id: id, remoteUpdatedAt: remoteUpdatedAt) }

    func tombstonedSessionIds() -> [String] { tombstones.remotelyTombstonedSessionIds() }

    func allSessionIds() -> [String] { inboundSessions.allSessionIds() }

    func compactMarkers(sessionId: String) -> [CompactMarker] { markers.list(sessionId: sessionId) }

    func deleteLocalCompactMarker(id: String) -> Bool { markers.deleteLocal(id: id) }

    func deleteCompactMarkers(sessionId: String) { markers.deleteAll(sessionId: sessionId, markDirty: dirty) }

    @discardableResult
    func repairSession(sessionId: String) -> RepairReport { repair.repair(sessionId: sessionId, markDirty: dirty) }

    @discardableResult
    func repairSessionIfNeeded(sessionId: String) -> RepairReport { repair.repairIfNeeded(sessionId: sessionId, markDirty: dirty) }

    func fetchUsageStats() -> [UsageRecord] { usage.records() }

    func fetchMostUsedModelId(since date: Date) -> String? { usage.mostUsedModelId(since: date) }

    func setSyncZoneName(_ name: String) { ledger.zoneName = name }

    func setSyncSendDeferred(_ value: Bool) { ledger.sendDeferred = value }

    func flushPendingSyncDirty() { ledger.flush() }

    func markDirty(recordType: String, recordId: String, operation: String = "upsert", priority: Int = 0) { ledger.mark(type: recordType, id: recordId, operation: operation, priority: priority) }

    func countBacklogBaseline() -> (sessions: Int, messages: Int, compactMarkers: Int, singletons: Int) { ledger.backlogBaseline() }

    func loadDirtyRecords(v2Only: Bool = false) -> [DirtyRecord] { ledger.nextBatch(uploadableOnly: v2Only) }

    func countDirtyV2ByPriority() -> (newCount: Int, migrationCount: Int) { ledger.uploadableCountsByPriority() }

    func countDirtyRecords() -> (total: Int, byType: [String: Int]) { ledger.countsByType() }

    func hasPendingUpsert(recordType: String, recordId: String) -> Bool { ledger.hasPendingUpsert(type: recordType, id: recordId) }

    func clearMigrationBacklog() -> Int { ledger.dropBacklog() }

    func countLocalV2Eligible() -> Int { estimates.localRowCount() }

    func clearDirtyRecord(recordName: String) { ledger.clear(recordName: recordName) }

    func markRecordsPushed(_ recordNames: [String]) { ledger.recordPushed(recordNames) }

    func requeuePushedRecordsForUpload() -> Int? { ledger.requeuePushed() }

    func clearAllPushedRecords() -> Int { ledger.clearPushed() }

    func countPushedRecords() -> Int { ledger.pushedCount() }

    func upsertSyncDevice(_ device: SyncDevice) { devices.save(device) }

    func listSyncDevices() -> [SyncDevice] { devices.all() }

    func deleteLocalMessage(messageId: String) { inboundMessages.deleteLocal(messageId: messageId) }

    func messageUpdatedAt(id: String) -> Date { inboundMessages.updatedAt(messageId: id) }

    func loadSingleMessage(id: String) -> RawMessage? { inboundMessages.load(messageId: id) }

    func estimateSessionsSize() -> Int64 { estimates.sessionsBytes() }

    func estimateSkillsSize() -> Int64 { estimates.skillsBytes() }

    func estimateProvidersSize() -> Int64 { estimates.providerConfigBytes() }

    func estimateEnvVarsSize() -> Int64 { estimates.envVarsBytes() }

    func restoreSession(_ session: ChatSession, memoryEnabled: Bool, modelBinding: String?) -> RestoreOutcome { restorer.restore(session, memoryEnabled: memoryEnabled, modelBinding: modelBinding) }

    func restoreCompactMarker(_ marker: CompactMarker) -> RestoreOutcome { restorer.restore(marker, markDirty: dirty) }

    func clearRestoreTombstone(sessionId: String) {
        guard !isSessionRunning(sessionId) else { return }
        tombstones.clearForRestore(sessionId: sessionId)
    }

    nonisolated func isSessionRunning(_ sessionId: String) -> Bool { ChatBackupRestorer.isRunning(sessionId) }

    func updateSessionTitle(_ id: String, title: String, category: String? = nil) {
        sessions.updateTitle(id, title: title, category: category)
        ledger.mark(type: "Session", id: id)
        NotificationCenter.default.post(name: .sessionDidUpdate, object: id)
    }

    func toggleSessionPin(_ id: String) -> Bool {
        let pinned = sessions.togglePin(id)
        ledger.mark(type: "Session", id: id)
        return pinned
    }

    func createFolder(name: String, icon: String? = nil, color: String? = nil, origin: String = "manual", desc: String? = nil) -> ChatFolder {
        let folder = folders.create(name: name, icon: icon, color: color, origin: origin, desc: desc)
        ledger.mark(type: "Folder", id: folder.id)
        return folder
    }

    func renameFolder(_ id: String, name: String, desc: String? = nil) {
        folders.rename(id, name: name, desc: desc)
        ledger.mark(type: "Folder", id: id)
    }

    func toggleFolderPin(_ id: String) -> Bool {
        let pinned = folders.togglePin(id)
        ledger.mark(type: "Folder", id: id)
        return pinned
    }

    func dissolveFolder(_ id: String) -> [String] {
        let freed = folders.dissolve(id)
        for session in freed { ledger.mark(type: "Session", id: session) }
        ledger.mark(type: "Folder", id: id, operation: "delete")
        return freed
    }

    func setFolderIfUnfiled(_ folderId: String, forSession sessionId: String) -> Bool {
        let wrote = folders.setFolderIfUnfiled(folderId, forSession: sessionId)
        if wrote { ledger.mark(type: "Session", id: sessionId) }
        return wrote
    }

    func deleteSession(_ id: String) {
        sessions.invalidateListCache()
        tombstones.queueCloudDeletion(ofSession: id, sessionDir: senkoBaseURL.appendingPathComponent(id), ledger: ledger)
        deleteSessionLocalOnly(id)
        tombstones.recordSession(id, deletedAt: Date())
    }

    func deleteSessionLocalOnly(_ id: String) {
        messages.deleteAll(sessionId: id, markDirty: dirty)
        markers.deleteAll(sessionId: id, markDirty: dirty)
        media.deleteAll(sessionId: id)
        sessions.deleteRow(id)
    }

    func appendMessages(_ batch: [RawMessage]) {
        let touched = messages.append(batch, markDirty: dirty)
        ledger.noteTouched(touched)
        // The session list and the open chat's title pill refresh from this.
        for id in touched {
            NotificationCenter.default.post(name: .sessionDidUpdate, object: id)
        }
    }

    func deleteCompactMarker(id: String) -> Bool {
        ledger.mark(type: "CompactMarker", id: id, operation: "delete")
        return markers.deleteLocal(id: id)
    }

    func saveWebAppShortcut(_ shortcut: WebAppShortcut) {
        let result = sql.write("""
            INSERT OR REPLACE INTO webapp_shortcuts
            (id, html_path, path_scope, scope_context, title, icon_ref, icon_cache_path, created_at, source_session_id)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
            """, [.text(shortcut.id), .text(shortcut.htmlPath), .text(shortcut.pathScope.rawValue),
                  .optionalText(shortcut.scopeContext), .text(shortcut.title), .text(shortcut.iconRef.encoded),
                  .optionalText(shortcut.iconCachePath), .time(shortcut.createdAt), .optionalText(shortcut.sourceSessionId)])
        if !result.finished { persistenceLogger.error("Could not save shortcut: \(sql.lastError)") }
    }

    @discardableResult
    func forceSyncSession(_ sessionId: String) -> Int {
        guard ledger.isTracking else { return 0 }
        return ledger.markSessionTree(sessionId, priority: 0).records
    }

    func forcePullSession(sessionId: String) async -> ForcePullOutcome {
        sessions.invalidateListCache()
        guard #available(iOS 17.0, *) else { return .failed(AppLocalized("Force Pull requires iOS 17 or newer.")) }
        let (records, error) = await SyncCore.shared.fetchSessionPortables(sessionId: sessionId)
        if let error { return .failed(error.localizedDescription) }
        guard !records.isEmpty else { return .cloudEmpty }
        let removed = inboundSessions.discardTranscriptForReplay(sessionId: sessionId)
        await SyncCore.shared.applyPortables(records, transportName: "Force Pull")
        return .applied(pulledFromCloud: records.count, localDeleted: removed.deletedRows)
    }

    func mergeRemoteSession(_ session: ChatSession, fromDeviceId: String, memoryEnabled: Bool = true,
                            modelBinding: String? = nil, remotePinnedAtRaw: Date? = nil,
                            remoteFolderId: String? = nil, remoteHasFolderField: Bool = false) {
        inboundSessions.merge(InboundSession(session: session, deviceId: fromDeviceId,
            memoryEnabled: memoryEnabled, modelBinding: modelBinding, pinnedAtRaw: remotePinnedAtRaw,
            folder: remoteHasFolderField ? .present(remoteFolderId) : .absent))
    }

    func mergeRemoteMessage(id: String, sessionId: String, role: String, partsJson: String, createdAt: Date,
                            tokenUsageJson: String?, sortOrder: Int, reasoningContent: String?, streamInterruptCount: Int,
                            updatedAt: Date? = nil, modelId: String? = nil, modelDisplayName: String? = nil,
                            providerType: String? = nil, providerInstanceId: String? = nil) {
        inboundMessages.merge(InboundMessage(id: id, sessionId: sessionId, role: role, partsJson: partsJson,
            createdAt: createdAt, tokenUsageJson: tokenUsageJson, sortOrderHint: sortOrder, reasoningContent: reasoningContent,
            streamInterruptCount: streamInterruptCount, updatedAt: updatedAt, modelId: modelId,
            modelDisplayName: modelDisplayName, providerType: providerType, providerInstanceId: providerInstanceId))
    }

    func restoreMessage(id: String, sessionId: String, role: String, partsJson: String, createdAt: Date,
                        tokenUsageJson: String?, sortOrder: Int, reasoningContent: String?, streamInterruptCount: Int,
                        updatedAt: Date, modelId: String? = nil, modelDisplayName: String? = nil,
                        providerType: String? = nil, providerInstanceId: String? = nil) -> RestoreOutcome {
        restorer.restore(RestoredMessage(id: id, sessionId: sessionId, role: role, partsJson: partsJson,
            createdAt: createdAt, tokenUsageJson: tokenUsageJson, sortOrder: sortOrder, reasoningContent: reasoningContent,
            streamInterruptCount: streamInterruptCount, updatedAt: updatedAt, modelId: modelId,
            modelDisplayName: modelDisplayName, providerType: providerType, providerInstanceId: providerInstanceId))
    }

    private final class BacklogAdmission: @unchecked Sendable {
        private let lock = NSLock()
        private var running = false
        func begin(force: Bool) -> Bool {
            lock.lock(); defer { lock.unlock() }
            if running && !force { return false }
            running = true
            return true
        }
        func end() { lock.lock(); running = false; lock.unlock() }
    }
    private static let backlogAdmission = BacklogAdmission()

    func markAllLocalForReupload(force: Bool = false) {
        guard ledger.isTracking else { return }
        let initial = force || !UserDefaults.standard.bool(forKey: SyncDirtyLedger.BacklogKey.initialMarked)
        if initial { ledger.stageInitialBacklog() }
        guard Self.backlogAdmission.begin(force: initial) else { return }
        Task.detached(priority: .utility) { [weak self] in
            defer { Task { @MainActor in Self.backlogAdmission.end() } }
            guard let self else { return }
            while !Task.isCancelled {
                guard await self.stageHistoricalWindow() else { return }
                await self.waitForQueueBelow(5_000, upTo: 30 * 60)
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
    }

    private func stageHistoricalWindow() -> Bool {
        switch ledger.stageNextHistoricalWindow() {
        case .staged: return true
        case .canceled, .drained, .finished: return false
        }
    }

    func eraseLocalConversations() throws -> [String] {
        guard connection.isUsable() else { throw LocalDataEraser.unavailable() }
        let erased = try eraser.erase(sessionIds: listSessions().map(\.id))
        ledger.forgetTouchedSessions()
        invalidateSessionListCache()
        return erased
    }

    private func waitForQueueBelow(_ threshold: Int, upTo limit: TimeInterval) async {
        let deadline = Date().addingTimeInterval(limit)
        while Date() < deadline, !Task.isCancelled, ledger.countsByType().total >= threshold {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
        }
    }
}
