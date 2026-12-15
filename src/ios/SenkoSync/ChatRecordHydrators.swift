import Foundation

// Hydrators for the chat records: sessions, messages, compact markers,
// folders and session files (icloud-sync spec §6.1–§6.5). The merge rules
// themselves live in `ChatStore` (RemoteSessionMerger, RemoteMessageMerger);
// these closures read the record with its defaults and hand it over.

@MainActor
enum ChatRecordHydrators {
    static func register(into hydrators: SyncCoreHydrators, store: ChatStore) {
        registerSessions(hydrators, store)
        registerMessages(hydrators, store)
        registerCompactMarkers(hydrators, store)
        registerFolders(hydrators, store)
        registerSessionFiles(hydrators, store)
    }

    // MARK: - SessionV2

    private static func registerSessions(_ hydrators: SyncCoreHydrators, _ store: ChatStore) {
        let metadata = SyncedRecordTypes.session
        hydrators.register(
            recordType: metadata.recordType,
            builder: { id in
                guard let session = await store.getSession(id) else { return nil }
                let extras = await store.getSessionExtras(id)
                let record = SyncedSession.from(session, memoryEnabled: extras.memoryEnabled,
                                                modelBinding: extras.modelBinding)
                return metadata.buildPortable(record)
            },
            merger: { record in
                guard let inbound = inboundSession(record) else { return }
                await store.mergeRemoteSession(inbound.session, fromDeviceId: "",
                                               memoryEnabled: inbound.memoryEnabled,
                                               modelBinding: inbound.modelBinding,
                                               remotePinnedAtRaw: inbound.pinnedAt,
                                               remoteFolderId: inbound.folderId,
                                               remoteHasFolderField: inbound.hasFolderField)
            },
            deletionApplier: { id in
                guard HydratorIDs.isPathSafe(id) else { return }
                await TombstoneManager.shared.applyRemoteSessionDeletion(sessionId: id)
            })
    }

    struct InboundSessionFields {
        let session: ChatSession
        let memoryEnabled: Bool
        let modelBinding: String?
        let pinnedAt: Date?
        let folderId: String?
        let hasFolderField: Bool
    }

    /// The session a `SessionV2` record describes, or nil when it lacks a
    /// usable `sessionId`. `folderId` counts as sent only when the key is on
    /// the record (R4: a null cannot travel, so older peers look the same as
    /// "no opinion").
    static func inboundSession(_ record: PortableRecord, now: Date = Date()) -> InboundSessionFields? {
        guard let id = record.required("sessionId"), HydratorIDs.isPathSafe(id) else { return nil }
        let session = ChatSession(id: id, title: record.string("title"), category: record.string("category"),
                                  modelId: record.string("modelId") ?? "unknown",
                                  createdAt: record.date("createdAt") ?? now, updatedAt: record.lwwClock,
                                  documentRef: record.string("documentRef").flatMap { DocumentRef(json: $0) })
        return InboundSessionFields(session: session, memoryEnabled: record.bool("memoryEnabled") ?? true,
                                    modelBinding: record.string("modelBinding"), pinnedAt: record.date("pinnedAt"),
                                    folderId: record.string("folderId"), hasFolderField: record.carries("folderId"))
    }

    // MARK: - MessageV2

    private static func registerMessages(_ hydrators: SyncCoreHydrators, _ store: ChatStore) {
        let metadata = SyncedRecordTypes.message
        hydrators.register(
            recordType: metadata.recordType,
            builder: { id in
                guard let message = await store.loadSingleMessage(id: id) else { return nil }
                let updatedAt = await store.messageUpdatedAt(id: id)
                return metadata.buildPortable(SyncedMessage.from(message, updatedAt: updatedAt))
            },
            merger: { record in
                guard let id = record.required("messageId"), let sessionId = record.required("sessionId"),
                      let role = record.required("role"), let createdAt = record.date("createdAt") else { return }
                // A message without `updatedAt` (older sender) is compared on
                // its `createdAt` by the merger.
                await store.mergeRemoteMessage(
                    id: id, sessionId: sessionId, role: role, partsJson: record.string("partsJson") ?? "[]",
                    createdAt: createdAt, tokenUsageJson: record.string("tokenUsageJson"),
                    sortOrder: record.int("sortOrder") ?? 0, reasoningContent: record.string("reasoningContent"),
                    streamInterruptCount: record.int("streamInterruptCount") ?? 0, updatedAt: record.date("updatedAt"),
                    modelId: record.string("modelId"), modelDisplayName: record.string("modelDisplayName"),
                    providerType: record.string("providerType"), providerInstanceId: record.string("providerInstanceId"))
            },
            deletionApplier: { id in
                await store.deleteLocalMessage(messageId: id)
            })
    }

    // MARK: - CompactMarkerV2

    private static func registerCompactMarkers(_ hydrators: SyncCoreHydrators, _ store: ChatStore) {
        let metadata = SyncedRecordTypes.compactMarker
        hydrators.register(
            recordType: metadata.recordType,
            builder: { id in
                guard let marker = await store.getCompactMarker(id: id) else { return nil }
                return metadata.buildPortable(SyncedCompactMarker.from(marker))
            },
            merger: { record in
                guard let marker = inboundMarker(record) else { return }
                // The store replaces only on a strictly newer createdAt and
                // queues what it wrote for upload (R16, kept).
                await store.mergeRemoteCompactMarker(marker)
            },
            deletionApplier: { id in
                await store.deleteLocalCompactMarker(id: id)
            })
    }

    static func inboundMarker(_ record: PortableRecord, now: Date = Date()) -> CompactMarker? {
        guard let id = record.required("markerId"), let sessionId = record.required("sessionId") else { return nil }
        return CompactMarker(id: id, sessionId: sessionId, summary: record.string("summary") ?? "",
                             firstKeptSortOrder: record.int("firstKeptSortOrder") ?? 0,
                             compactedCount: record.int("compactedCount") ?? 0,
                             createdAt: record.date("createdAt") ?? now,
                             uiBoundarySortOrder: record.int("uiBoundarySortOrder"),
                             boundaryMessageId: record.string("boundaryMessageId"),
                             firstKeptMessageId: record.string("firstKeptMessageId"),
                             lastCompactedMessageId: record.string("lastCompactedMessageId"),
                             version: record.int("markerVersion") ?? 1)
    }

    // MARK: - FolderV2

    private static func registerFolders(_ hydrators: SyncCoreHydrators, _ store: ChatStore) {
        let metadata = SyncedRecordTypes.folder
        hydrators.register(
            recordType: metadata.recordType,
            builder: { id in
                guard let folder = await store.getFolder(id) else { return nil }
                return metadata.buildPortable(SyncedFolder.from(folder))
            },
            merger: { record in
                guard let folder = inboundFolder(record) else { return }
                if await store.isRecentlyDeletedRecord(type: "Folder", id: folder.id, remoteUpdatedAt: record.lwwClock) {
                    hydratorLog.info("[iCloud] FolderV2 \(folder.id.prefix(8)) refused: deleted here")
                    return
                }
                // An equal or newer local row wins (store rule).
                await store.applyRemoteFolder(folder)
            },
            deletionApplier: { id in
                // Members become ungrouped, the row goes, a record tombstone
                // is written; no session is deleted and nothing is queued.
                await store.applyRemoteFolderDeletion(id: id)
            })
    }

    static func inboundFolder(_ record: PortableRecord, now: Date = Date()) -> ChatFolder? {
        guard let id = record.required("folderId"), let name = record.required("name") else { return nil }
        return ChatFolder(id: id, name: name, icon: record.string("icon"), color: record.string("color"),
                          origin: record.string("origin") ?? "manual", sortIndex: record.int("sortIndex") ?? 0,
                          pinnedAt: record.date("pinnedAt"), desc: record.string("desc"),
                          createdAt: record.date("createdAt") ?? now, updatedAt: record.lwwClock)
    }

    // MARK: - SessionFileV2

    private static func registerSessionFiles(_ hydrators: SyncCoreHydrators, _ store: ChatStore) {
        let base = store.senkoBaseURL
        // No deletion applier: inbound file deletes are ignored (R5, kept).
        hydrators.register(
            recordType: SyncedRecordTypes.sessionFile.recordType,
            builder: { id in
                await Task.detached(priority: .utility) {
                    buildSessionFile(id: id, base: base, maxBytes: UploadPolicy.maxFileSizeBytes)
                }.value
            },
            merger: { record in
                guard let sessionId = record.required("sessionId"),
                      let relativePath = record.required("relativePath"),
                      let asset = record.assets["asset"] else { return }
                let clock = record.lwwClock
                guard HydratorIDs.isPathSafe(sessionId), HydratorIDs.isSyncedRelativePath(relativePath) else {
                    hydratorLog.warning("[iCloud] SessionFileV2 refused: unsafe path \(relativePath.prefix(64))")
                    return
                }
                if await store.isResurrectionOfDeleted(sessionId, remoteUpdatedAt: clock) { return }
                let target = base.appendingPathComponent(sessionId, isDirectory: true)
                    .appendingPathComponent(relativePath)
                let source = asset.fileURL
                _ = await Task.detached(priority: .utility) {
                    applySessionFile(from: source, to: target, remoteClock: clock)
                }.value
            })
    }

    /// The outbound record for `<sessionId>:<relativePath>`, or nil when the id
    /// doesn't split, the file is gone or it is over the size cap (the ledger
    /// row is then cleared).
    nonisolated static func buildSessionFile(id: String, base: URL, maxBytes: Int) -> PortableRecord? {
        guard let colon = id.firstIndex(of: ":") else { return nil }
        let sessionId = String(id[..<colon])
        let relativePath = String(id[id.index(after: colon)...])
        guard HydratorIDs.isPathSafe(sessionId), !relativePath.isEmpty,
              relativePath.split(separator: "/", omittingEmptySubsequences: false).allSatisfy({ HydratorIDs.isPathSafe(String($0)) })
        else { return nil }
        let url = base.appendingPathComponent(sessionId, isDirectory: true).appendingPathComponent(relativePath)
        guard let file = HydratorFiles.attributes(url), file.size <= maxBytes else { return nil }
        let record = SyncedSessionFile(sessionId: sessionId, relativePath: relativePath, fileSize: file.size,
                                       mimeType: SyncedSessionFile.mimeType(forPath: relativePath),
                                       updatedAt: file.mtime, fileURL: url)
        return SyncedRecordTypes.sessionFile.buildPortable(record)
    }

    /// A local file more than 5 s newer than the remote clock is kept;
    /// otherwise the asset replaces it. The copy goes to a sibling temp file
    /// first, so a failed copy never leaves the file missing.
    @discardableResult
    nonisolated static func applySessionFile(from source: URL, to target: URL, remoteClock: Date) -> Bool {
        let fm = FileManager.default
        if let local = HydratorFiles.mtime(target), local.timeIntervalSince(remoteClock) > 5 {
            return false
        }
        do {
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            let staged = target.deletingLastPathComponent()
                .appendingPathComponent(".sync-\(UUID().uuidString)-\(target.lastPathComponent)")
            try fm.copyItem(at: source, to: staged)
            // The local mtime is the copy time, never the sender's clock.
            try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: staged.path)
            if fm.fileExists(atPath: target.path) {
                _ = try fm.replaceItemAt(target, withItemAt: staged)
            } else {
                try fm.moveItem(at: staged, to: target)
            }
            return true
        } catch {
            hydratorLog.warning("[iCloud] SessionFileV2 apply failed: \(error.localizedDescription)")
            return false
        }
    }
}
