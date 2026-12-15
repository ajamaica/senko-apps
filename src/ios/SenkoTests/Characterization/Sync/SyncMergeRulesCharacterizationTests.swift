import Foundation
import XCTest
@testable import Senko

/// Inbound merge rules per record type, driven through the hydrator registry
/// exactly as the sync core applies a fetched record, against the app's own
/// stores with fresh ids (icloud-sync spec §5.4, §6; scenarios 10–13).
@MainActor
final class SyncMergeRulesCharacterizationTests: XCTestCase {
    private var snapshot: SyncDefaultsSnapshot!
    private var sessions: [String] = []
    private var folders: [String] = []
    private var memoryFiles: [URL: Data?] = [:]

    private var h: SyncCoreHydrators { SyncCoreHydrators.shared }
    private var store: ChatStore { ChatStore.shared }
    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    override func setUp() async throws {
        snapshot = SyncDefaultsSnapshot(keys: UploadPolicy.Category.allCases.map(\.defaultsKey))
        for c in UploadPolicy.Category.allCases { UploadPolicy.setEnabled(c, true) }
        // A fresh install's first schema pass skips sync_dirty_records.priority /
        // created_at and sync_devices.upload_types (pinned quirk, see
        // ChatStoreSchemaMigrationTests); a clean simulator's host app has only
        // opened the shared DB once, so give it the second pass.
        await store.reloadDatabase()
        SyncedTypesBootstrap.registerAll()
        await ChatStoreSyncHydrators.registerAll()
    }

    override func tearDown() async throws {
        for id in sessions {
            await store.deleteSessionLocalOnly(id)
            try? FileManager.default.removeItem(at: CharDB.senkoBase.appendingPathComponent(id))
        }
        for id in folders { await store.applyRemoteFolderDeletion(id: id) }
        for (url, data) in memoryFiles {
            if let data { try? data.write(to: url) } else { try? FileManager.default.removeItem(at: url) }
        }
        snapshot.restore()
    }

    private func newSessionId() -> String {
        let id = "char-sync-\(UUID().uuidString)"
        sessions.append(id)
        return id
    }

    private func rec(_ type: String, _ id: String, _ fields: [String: PortableFieldValue],
                     assets: [String: PortableAsset] = [:], clock: Date? = nil) -> PortableRecord {
        PortableRecord(id: SyncRecordID(type: type, id: id), fields: fields, assets: assets, updatedAt: clock ?? t0)
    }

    // MARK: - SessionV2

    func testSessionDefaultsWhenOnlyTheIdArrives() async {
        let sid = newSessionId()
        await h.mergeRemote(rec("SessionV2", sid, ["sessionId": .string(sid)]))
        let s = await store.getSession(sid)
        XCTAssertEqual(s?.modelId, "unknown")
        XCTAssertNil(s?.title)
        XCTAssertEqual(s?.updatedAt, t0, "updatedAt falls back to the record clock")
        let extras = await store.getSessionExtras(sid)
        XCTAssertTrue(extras.memoryEnabled)
    }

    func testSessionWithoutIdOrWrongKindIsIgnored() async {
        let sid = newSessionId()
        await h.mergeRemote(rec("SessionV2", sid, ["title": .string("x")]))
        await h.mergeRemote(rec("SessionV2", sid, ["sessionId": .int(5)]))
        let s = await store.getSession(sid)
        XCTAssertNil(s)
    }

    func testSessionLWWStrictlyNewerWins() async {
        let sid = newSessionId()
        func s(_ title: String, _ at: TimeInterval) -> PortableRecord {
            rec("SessionV2", sid, ["sessionId": .string(sid), "title": .string(title), "modelId": .string("m"),
                                   "createdAt": .date(t0), "updatedAt": .date(t0.addingTimeInterval(at))])
        }
        await h.mergeRemote(s("first", 10))
        await h.mergeRemote(s("older", 5))
        var got = await store.getSession(sid)
        XCTAssertEqual(got?.title, "first")
        await h.mergeRemote(s("equal", 10))
        got = await store.getSession(sid)
        XCTAssertEqual(got?.title, "first", "equal clock keeps local")
        await h.mergeRemote(s("newer", 11))
        got = await store.getSession(sid)
        XCTAssertEqual(got?.title, "newer")
    }

    func testFolderKeyPresenceRules() async {
        let sid = newSessionId()
        func s(_ at: TimeInterval, _ folder: PortableFieldValue?) -> PortableRecord {
            var f: [String: PortableFieldValue] = ["sessionId": .string(sid), "modelId": .string("m"),
                                                   "updatedAt": .date(t0.addingTimeInterval(at))]
            if let folder { f["folderId"] = folder }
            return rec("SessionV2", sid, f)
        }
        await h.mergeRemote(s(1, .string("F-1")))
        var got = await store.getSession(sid)
        XCTAssertEqual(got?.folderId, "F-1")
        await h.mergeRemote(s(2, nil))
        got = await store.getSession(sid)
        XCTAssertEqual(got?.folderId, "F-1", "an absent key never ungroups")
        await h.mergeRemote(s(3, .null))
        got = await store.getSession(sid)
        XCTAssertNil(got?.folderId, "a present null ungroups (only reachable in-process; the wire drops nulls, R4)")
    }

    func testSessionTombstoneEdge() async {
        let sid = newSessionId()
        await store.recordDeletedSessionTombstone(sid, at: t0)
        func s(_ at: TimeInterval) -> PortableRecord {
            rec("SessionV2", sid, ["sessionId": .string(sid), "modelId": .string("m"), "updatedAt": .date(t0.addingTimeInterval(at))])
        }
        await h.mergeRemote(s(5))
        var got = await store.getSession(sid)
        XCTAssertNil(got, "≤ deleted_at + 5 s is the deleted copy echoing")
        await h.mergeRemote(s(5.5))
        got = await store.getSession(sid)
        XCTAssertNotNil(got)
    }

    func testDisabledCategoryIsNeitherMergedNorDeleted() async {
        let sid = newSessionId()
        UploadPolicy.setEnabled(.chatSessions, false)
        await h.mergeRemote(rec("SessionV2", sid, ["sessionId": .string(sid)]))
        var got = await store.getSession(sid)
        XCTAssertNil(got)
        UploadPolicy.setEnabled(.chatSessions, true)
        await h.mergeRemote(rec("SessionV2", sid, ["sessionId": .string(sid)]))
        UploadPolicy.setEnabled(.chatSessions, false)
        await h.applyRemoteDeletion(SyncRecordID(type: "SessionV2", id: sid))
        got = await store.getSession(sid)
        XCTAssertNotNil(got, "a disabled category ignores inbound deletes too")
        UploadPolicy.setEnabled(.chatSessions, true)
        await h.applyRemoteDeletion(SyncRecordID(type: "SessionV2", id: sid))
        got = await store.getSession(sid)
        XCTAssertNil(got, "an inbound SessionV2 delete hard-deletes locally")
    }

    // MARK: - FolderV2

    func testFolderRules() async {
        let fid = "char-folder-\(UUID().uuidString)"
        folders.append(fid)
        func f(_ name: String, _ at: TimeInterval) -> PortableRecord {
            rec("FolderV2", fid, ["folderId": .string(fid), "name": .string(name), "updatedAt": .date(t0.addingTimeInterval(at))])
        }
        await h.mergeRemote(f("", 1))
        var got = await store.getFolder(fid)
        XCTAssertNil(got, "an empty name is ignored")
        await h.mergeRemote(f("Work", 10))
        got = await store.getFolder(fid)
        XCTAssertEqual(got?.name, "Work")
        XCTAssertEqual(got?.origin, "manual")
        XCTAssertEqual(got?.sortIndex, 0)
        await h.mergeRemote(f("Same clock", 10))
        got = await store.getFolder(fid)
        XCTAssertEqual(got?.name, "Work", "equal local wins")
        await h.mergeRemote(f("Renamed", 11))
        got = await store.getFolder(fid)
        XCTAssertEqual(got?.name, "Renamed")

        let sid = newSessionId()
        await h.mergeRemote(rec("SessionV2", sid, ["sessionId": .string(sid), "folderId": .string(fid)]))
        await h.applyRemoteDeletion(SyncRecordID(type: "FolderV2", id: fid))
        got = await store.getFolder(fid)
        XCTAssertNil(got)
        let member = await store.getSession(sid)
        XCTAssertNotNil(member, "deleting a folder never deletes its sessions")
        XCTAssertNil(member?.folderId)
        let deletedAt = await store.isRecentlyDeletedRecord(type: "Folder", id: fid, remoteUpdatedAt: Date())
        XCTAssertTrue(deletedAt, "an inbound folder delete writes a record tombstone")
        await h.mergeRemote(f("Back", 12))
        got = await store.getFolder(fid)
        XCTAssertNil(got, "tombstoned folder refused")
    }

    // MARK: - CompactMarkerV2

    func testCompactMarkerCreatedAtRule() async {
        let sid = newSessionId()
        await h.mergeRemote(rec("SessionV2", sid, ["sessionId": .string(sid)]))
        let mid = "char-marker-\(UUID().uuidString)"
        func m(_ summary: String, _ at: TimeInterval) -> PortableRecord {
            rec("CompactMarkerV2", mid, ["markerId": .string(mid), "sessionId": .string(sid),
                                         "summary": .string(summary), "createdAt": .date(t0.addingTimeInterval(at))])
        }
        await h.mergeRemote(m("one", 10))
        var got = await store.getCompactMarker(id: mid)
        XCTAssertEqual(got?.summary, "one")
        XCTAssertEqual(got?.version, 1, "missing markerVersion = 1")
        XCTAssertEqual(got?.firstKeptSortOrder, 0)
        await h.mergeRemote(m("same", 10))
        got = await store.getCompactMarker(id: mid)
        XCTAssertEqual(got?.summary, "one")
        await h.mergeRemote(m("newer", 11))
        got = await store.getCompactMarker(id: mid)
        XCTAssertEqual(got?.summary, "newer")
        await h.applyRemoteDeletion(SyncRecordID(type: "CompactMarkerV2", id: mid))
        got = await store.getCompactMarker(id: mid)
        XCTAssertNil(got)
    }

    // MARK: - SessionFileV2

    func testSessionFileSlackAndGuards() async throws {
        let sid = newSessionId()
        let dest = CharDB.senkoBase.appendingPathComponent("\(sid)/workspace/notes.txt")
        let remote = SyncTempFile.make(bytes: 5, name: "remote.txt")
        func sf(_ clock: Date, asset: Bool = true) -> PortableRecord {
            rec("SessionFileV2", "\(sid):workspace/notes.txt",
                ["sessionId": .string(sid), "relativePath": .string("workspace/notes.txt"), "updatedAt": .date(clock)],
                assets: asset ? ["asset": PortableAsset(key: "asset", fileURL: remote, size: 5, mimeType: nil)] : [:])
        }
        await h.mergeRemote(sf(t0, asset: false))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dest.path), "no asset → ignored")

        await h.mergeRemote(sf(t0))
        XCTAssertEqual(try Data(contentsOf: dest).count, 5, "missing local file → applied")

        try Data("local edit".utf8).write(to: dest)
        let localMtime = Date()
        try FileManager.default.setAttributes([.modificationDate: localMtime], ofItemAtPath: dest.path)
        await h.mergeRemote(sf(localMtime.addingTimeInterval(-6)))
        XCTAssertEqual(try String(contentsOf: dest, encoding: .utf8), "local edit", "local > 5 s newer is kept")
        await h.mergeRemote(sf(localMtime.addingTimeInterval(-4)))
        XCTAssertEqual(try Data(contentsOf: dest).count, 5, "within the 5 s slack the remote copy wins")

        await h.applyRemoteDeletion(SyncRecordID(type: "SessionFileV2", id: "\(sid):workspace/notes.txt"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dest.path), "no deletion applier: inbound file deletes are ignored (R5)")

        let gone = newSessionId()
        await store.recordDeletedSessionTombstone(gone, at: t0)
        await h.mergeRemote(rec("SessionFileV2", "\(gone):workspace/a.txt",
                                ["sessionId": .string(gone), "relativePath": .string("workspace/a.txt"), "updatedAt": .date(t0)],
                                assets: ["asset": PortableAsset(key: "asset", fileURL: remote, size: 5, mimeType: nil)]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: CharDB.senkoBase.appendingPathComponent("\(gone)/workspace/a.txt").path))
    }

    // MARK: - SyncDeviceV2

    func testDeviceUpsert() async {
        let did = "char-device-\(UUID().uuidString)"
        await h.mergeRemote(rec("SyncDeviceV2", did, ["deviceId": .string(did), "uploadTypes": .string("skills,,memory,"),
                                                      "lastSeen": .date(t0)]))
        let dev = await store.listSyncDevices().first { $0.id == did }
        XCTAssertEqual(dev?.deviceName, "Unknown")
        XCTAssertEqual(dev?.zoneName, "senko-devices")
        XCTAssertEqual(dev?.osVersion, "")
        XCTAssertEqual(dev?.uploadTypes, ["skills", "memory"])
        XCTAssertEqual(dev?.lastSeen, t0)
        await h.applyRemoteDeletion(SyncRecordID(type: "SyncDeviceV2", id: did))
        let still = await store.listSyncDevices().contains { $0.id == did }
        XCTAssertTrue(still, "no deletion applier for devices")
        CharDB.exec("DELETE FROM sync_devices WHERE device_id = '\(did)'", at: chatDB())
    }

    private func chatDB() -> URL {
        LegacyStorageMigration.chatDatabase(in: CharDB.senkoChat)
    }

    // MARK: - Memory (scenarios 12, 13)

    private func memoryURL(_ name: String) -> URL {
        let url = AIChatViewModel.senkoMemoryPersistentDir.appendingPathComponent(name)
        if memoryFiles.index(forKey: url) == nil { memoryFiles[url] = try? Data(contentsOf: url) }
        return url
    }

    func testMemoryGlobalRules() async throws {
        let url = memoryURL("GLOBAL.md")
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "same".write(to: url, atomically: true, encoding: .utf8)
        let oldMtime = Date(timeIntervalSince1970: 1_600_000_000)
        try FileManager.default.setAttributes([.modificationDate: oldMtime], ofItemAtPath: url.path)
        func g(_ text: String, _ clock: Date) -> PortableRecord {
            rec("MemoryGlobalV2", "memory-global", ["contentMarkdown": .string(text), "updatedAt": .date(clock)])
        }
        func mtime() -> Date { (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date) ?? .distantPast }

        await h.mergeRemote(g("same", Date()))
        XCTAssertEqual(mtime(), oldMtime, "identical content: untouched")
        await h.mergeRemote(g("older", oldMtime))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "same", "local mtime ≥ remote: skip")
        let remoteClock = Date(timeIntervalSince1970: 1_650_000_000)
        await h.mergeRemote(g("newer", remoteClock))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "newer")
        XCTAssertEqual(mtime(), remoteClock, "mtime set to the remote clock")
    }

    private static let dayKey = "2001-02-03"

    private func daily(_ entries: [(String, String)]) -> PortableRecord {
        let json = String(decoding: try! JSONSerialization.data(withJSONObject: entries.map { ["timestamp": $0.0, "content": $0.1] }),
                          as: UTF8.self)
        return rec("MemoryDailyV2", Self.dayKey, ["dateKey": .string(Self.dayKey), "entriesJson": .string(json)])
    }

    func testMemoryDailyUnionBytes() async throws {
        let url = memoryURL("\(Self.dayKey).md")
        try? FileManager.default.removeItem(at: url)
        await h.mergeRemote(daily([("2001-02-03 09:00:00", "a"), ("2001-02-03 10:00:00", "b\nline")]))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8),
                       "<!-- 2001-02-03 10:00:00 -->\nb\nline\n\n<!-- 2001-02-03 09:00:00 -->\na\n")

        // Identical duplicate → no write.
        let pinned = Date(timeIntervalSince1970: 1_600_000_000)
        try FileManager.default.setAttributes([.modificationDate: pinned], ofItemAtPath: url.path)
        await h.mergeRemote(daily([("2001-02-03 09:00:00", "a")]))
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date, pinned)

        // New timestamp → added; serialization newest first by string order.
        await h.mergeRemote(daily([("2001-02-03 11:00:00", "c")]))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8),
                       "<!-- 2001-02-03 11:00:00 -->\nc\n\n<!-- 2001-02-03 10:00:00 -->\nb\nline\n\n<!-- 2001-02-03 09:00:00 -->\na\n")
        XCTAssertNotEqual(try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date, pinned,
                          "the merged day is not backdated")
    }

    func testMemoryDailyConflictKeepsBothBlocks() async throws {
        let url = memoryURL("\(Self.dayKey).md")
        try "<!-- 2001-02-03 09:00:00 -->\nlocal\n".write(to: url, atomically: true, encoding: .utf8)
        await h.mergeRemote(daily([("2001-02-03 09:00:00", "remote")]))
        let text = try String(contentsOf: url, encoding: .utf8)
        let lines = text.components(separatedBy: "\n")
        XCTAssertEqual(lines.filter { $0.hasPrefix("<!-- ") }, ["<!-- 2001-02-03 09:00:00 -->", "<!-- 2001-02-03 09:00:00 -->"],
                       "the conflict key's #suffix is internal only: both blocks carry the plain timestamp")
        XCTAssertEqual(Set(lines.filter { !$0.isEmpty && !$0.hasPrefix("<!-- ") }), ["local", "remote"])
        XCTAssertEqual(text.count, "<!-- 2001-02-03 09:00:00 -->\nlocal\n\n<!-- 2001-02-03 09:00:00 -->\nremote\n".count)
    }

    /// The day file a first conflict merge writes holds two blocks with the
    /// same timestamp, in an order that varies per launch. Re-merging the same
    /// remote entry when "remote" is the second block is a no-op today.
    func testMemoryDailyReMergeWithRemoteSecondIsNoOp() async throws {
        let url = memoryURL("\(Self.dayKey).md")
        let file = "<!-- 2001-02-03 09:00:00 -->\nremote\n\n<!-- 2001-02-03 09:00:00 -->\nlocal\n"
        try file.write(to: url, atomically: true, encoding: .utf8)
        await h.mergeRemote(daily([("2001-02-03 09:00:00", "remote")]))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), file)
    }

    /// R7 (fixed in S4): re-merging the same conflict keeps both copies. The
    /// old code collapsed the two blocks to the last one when the remote copy
    /// was the *last* block and rewrote the day without the local entry; with
    /// stable conflict keys the re-merge is a no-op.
    func testMemoryDailyReMergeKeepsBothCopies() async throws {
        let url = memoryURL("\(Self.dayKey).md")
        let file = "<!-- 2001-02-03 09:00:00 -->\nlocal\n\n<!-- 2001-02-03 09:00:00 -->\nremote\n"
        try file.write(to: url, atomically: true, encoding: .utf8)
        await h.mergeRemote(daily([("2001-02-03 09:00:00", "remote")]))
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertEqual(text, file, "both copies kept, file untouched")
    }

    func testMemoryDailyBadPayloadIgnored() async throws {
        let url = memoryURL("\(Self.dayKey).md")
        try? FileManager.default.removeItem(at: url)
        await h.mergeRemote(rec("MemoryDailyV2", Self.dayKey, ["dateKey": .string(Self.dayKey), "entriesJson": .string("{}")]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }
}
