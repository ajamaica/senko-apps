import XCTest
@testable import Senko

/// Characterisation tests for ChatStore's folders: CRUD, pinning, filing and
/// dissolving, name lookup and the inbound FolderV2 paths.
final class ChatStoreFolderTests: XCTestCase {
    private var fx: ChatStoreFixture!

    override func setUp() async throws {
        fx = ChatStoreFixture()
    }

    override func tearDown() async throws {
        await fx.tearDown()
        fx = nil
    }

    private func setUpdatedAt(_ table: String, _ id: String, _ value: Double) {
        fx.exec("UPDATE \(table) SET updated_at = \(value) WHERE id = '\(id)'")
    }

    // MARK: CRUD

    func testCreateFolderRoundTripAndDescriptionCap() async throws {
        let store = fx.store
        let longDesc = "  " + String(repeating: "x", count: 150) + "  "
        let f = await store.createFolder(name: "Work", icon: "briefcase", color: "blue", origin: "ai", desc: longDesc)
        XCTAssertEqual(f.desc, String(repeating: "x", count: 100), "trimmed, then capped at 100")
        let fetchedGot = await store.getFolder(f.id)
        let got = try XCTUnwrap(fetchedGot)
        XCTAssertEqual(got.name, "Work")
        XCTAssertEqual(got.icon, "briefcase")
        XCTAssertEqual(got.color, "blue")
        XCTAssertEqual(got.origin, "ai")
        XCTAssertEqual(got.sortIndex, 0)
        XCTAssertNil(got.pinnedAt)
        XCTAssertEqual(got.desc, String(repeating: "x", count: 100))
        XCTAssertEqual(got.createdAt.timeIntervalSince1970, f.createdAt.timeIntervalSince1970, accuracy: 0.001)

        let blank = await store.createFolder(name: "Blank", desc: "   ")
        XCTAssertNil(blank.desc)
        let plain = await store.createFolder(name: "Plain")
        let fetchedPlainRow = await store.getFolder(plain.id)
        let plainRow = try XCTUnwrap(fetchedPlainRow)
        XCTAssertNil(plainRow.desc)
        XCTAssertNil(plainRow.icon)
        XCTAssertNil(plainRow.color)
        XCTAssertEqual(plainRow.origin, "manual")
        let missing = await store.getFolder("missing")
        XCTAssertNil(missing)
    }

    func testListFoldersOrdersByUpdatedAtDescending() async throws {
        let store = fx.store
        let a = await store.createFolder(name: "a")
        let b = await store.createFolder(name: "b")
        let c = await store.createFolder(name: "c")
        setUpdatedAt("folders", a.id, 200)
        setUpdatedAt("folders", b.id, 300)
        setUpdatedAt("folders", c.id, 100)
        let ids = await store.listFolders().map(\.id)
        XCTAssertEqual(ids, [b.id, a.id, c.id])
    }

    func testRenameFolderDescriptionRules() async throws {
        let store = fx.store
        let f = await store.createFolder(name: "Old", desc: "keep me")
        setUpdatedAt("folders", f.id, 100)

        await store.renameFolder(f.id, name: "New")
        let fetchedRow = await store.getFolder(f.id)
        var row = try XCTUnwrap(fetchedRow)
        XCTAssertEqual(row.name, "New")
        XCTAssertEqual(row.desc, "keep me", "nil desc leaves it alone")
        XCTAssertGreaterThan(row.updatedAt.timeIntervalSince1970, 100)

        await store.renameFolder(f.id, name: "New", desc: "  " + String(repeating: "y", count: 120))
        let fetchedRow2 = await store.getFolder(f.id)
        row = try XCTUnwrap(fetchedRow2)
        XCTAssertEqual(row.desc, String(repeating: "y", count: 100))

        await store.renameFolder(f.id, name: "New", desc: "   ")
        let fetchedRow3 = await store.getFolder(f.id)
        row = try XCTUnwrap(fetchedRow3)
        XCTAssertNil(row.desc, "blank desc clears it")
    }

    func testToggleFolderPinBumpsUpdatedAt() async throws {
        let store = fx.store
        let f = await store.createFolder(name: "F")
        setUpdatedAt("folders", f.id, 100)
        let pinned = await store.toggleFolderPin(f.id)
        XCTAssertTrue(pinned)
        let fetchedRow = await store.getFolder(f.id)
        var row = try XCTUnwrap(fetchedRow)
        XCTAssertNotNil(row.pinnedAt)
        XCTAssertGreaterThan(row.updatedAt.timeIntervalSince1970, 100)
        let unpinned = await store.toggleFolderPin(f.id)
        XCTAssertFalse(unpinned)
        let fetchedRow4 = await store.getFolder(f.id)
        row = try XCTUnwrap(fetchedRow4)
        XCTAssertNil(row.pinnedAt)
    }

    // MARK: Filing

    func testSetFolderAndMembersOrdering() async throws {
        let store = fx.store
        let f = await store.createFolder(name: "F")
        let s1 = await store.createSession(modelId: "m")
        let s2 = await store.createSession(modelId: "m")
        let s3 = await store.createSession(modelId: "m")
        setUpdatedAt("sessions", s1.id, 100)
        setUpdatedAt("sessions", s2.id, 300)
        setUpdatedAt("sessions", s3.id, 200)

        await store.setFolder(f.id, forSessions: [s1.id, s2.id, s3.id])
        var members = await store.sessionIdsInFolder(f.id)
        XCTAssertEqual(members, [s2.id, s3.id, s1.id])
        let s1Row = await store.getSession(s1.id)
        XCTAssertEqual(s1Row?.folderId, f.id)
        let s1UpdatedAt = s1Row?.updatedAt.timeIntervalSince1970
        XCTAssertEqual(s1UpdatedAt, 100, "filing does not bump updated_at")

        await store.setFolder(nil, forSessions: [s3.id])
        members = await store.sessionIdsInFolder(f.id)
        XCTAssertEqual(members, [s2.id, s1.id])
        let s3Row = await store.getSession(s3.id)
        XCTAssertNil(s3Row?.folderId)
        let listed = await store.listSessions().first { $0.id == s1.id }
        XCTAssertEqual(listed?.folderId, f.id)

        let activity = await store.folderLastActivity()
        XCTAssertEqual(activity, [f.id: Date(timeIntervalSince1970: 300)])
    }

    func testSetFolderIfUnfiledNeverOverridesAManualFiling() async throws {
        let store = fx.store
        let manual = await store.createFolder(name: "Manual")
        let auto = await store.createFolder(name: "Auto", origin: "ai")
        let s = await store.createSession(modelId: "m")

        var changed = await store.setFolderIfUnfiled(auto.id, forSession: s.id)
        XCTAssertTrue(changed)
        var row = await store.getSession(s.id)
        XCTAssertEqual(row?.folderId, auto.id)

        await store.setFolder(manual.id, forSessions: [s.id])
        changed = await store.setFolderIfUnfiled(auto.id, forSession: s.id)
        XCTAssertFalse(changed)
        row = await store.getSession(s.id)
        XCTAssertEqual(row?.folderId, manual.id)

        changed = await store.setFolderIfUnfiled(auto.id, forSession: "missing")
        XCTAssertFalse(changed)
    }

    func testDissolveFolderUnfilesMembersAndKeepsSessions() async throws {
        let store = fx.store
        let f = await store.createFolder(name: "F")
        let other = await store.createFolder(name: "Other")
        let s1 = await store.createSession(modelId: "m")
        let s2 = await store.createSession(modelId: "m")
        let s3 = await store.createSession(modelId: "m")
        setUpdatedAt("sessions", s1.id, 100)
        setUpdatedAt("sessions", s2.id, 200)
        await store.setFolder(f.id, forSessions: [s1.id, s2.id])
        await store.setFolder(other.id, forSessions: [s3.id])

        let freed = await store.dissolveFolder(f.id)
        XCTAssertEqual(freed, [s2.id, s1.id])
        let gone = await store.getFolder(f.id)
        XCTAssertNil(gone)
        for id in [s1.id, s2.id] {
            let row = await store.getSession(id)
            XCTAssertNotNil(row)
            XCTAssertNil(row?.folderId)
        }
        let s3Row = await store.getSession(s3.id)
        XCTAssertEqual(s3Row?.folderId, other.id)
        let count = await store.sessionCount()
        XCTAssertEqual(count, 3)
    }

    func testFolderWritesQueueSyncRecords() async throws {
        try XCTSkipUnless(UploadPolicy.allowsRecordType("Folder") && UploadPolicy.allowsRecordType("Session"))
        await fx.enableDirtyTracking()
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        let f = await store.createFolder(name: "F")
        XCTAssertEqual(fx.dirtyRows(), ["FolderV2|\(f.id)|upsert"])

        fx.exec("DELETE FROM sync_dirty_records")
        await store.renameFolder(f.id, name: "G")
        _ = await store.toggleFolderPin(f.id)
        XCTAssertEqual(fx.dirtyRows(), ["FolderV2|\(f.id)|upsert"])

        fx.exec("DELETE FROM sync_dirty_records")
        await store.setFolder(f.id, forSessions: [s.id])
        XCTAssertEqual(fx.dirtyRows(), ["SessionV2|\(s.id)|upsert"])

        fx.exec("DELETE FROM sync_dirty_records")
        let unchanged = await store.setFolderIfUnfiled(f.id, forSession: s.id)
        XCTAssertFalse(unchanged)
        XCTAssertEqual(fx.dirtyRows(), [], "no change → no dirty row")

        let freed = await store.dissolveFolder(f.id)
        XCTAssertEqual(freed, [s.id])
        XCTAssertEqual(fx.dirtyRows(), ["FolderV2|\(f.id)|delete", "SessionV2|\(s.id)|upsert"])
        let tombstoned = await store.isRecentlyDeletedRecord(type: "Folder", id: f.id, remoteUpdatedAt: Date())
        XCTAssertTrue(tombstoned, "a Folder delete leaves a record tombstone")
    }

    // MARK: Name lookup

    func testFindFolderByNameIsTrimmedAndCaseInsensitive() async throws {
        let store = fx.store
        let work = await store.createFolder(name: "Work")
        var found = await store.findFolderByName("  work ")
        XCTAssertEqual(found?.id, work.id)
        found = await store.findFolderByName("   ")
        XCTAssertNil(found)
        found = await store.findFolderByName("play")
        XCTAssertNil(found)
    }

    func testFindFolderByNamePrefersMostActiveThenOldest() async throws {
        let store = fx.store
        // Both empty: the older folder wins.
        await store.applyRemoteFolder(ChatFolder(id: "old", name: "Work",
                                                 createdAt: Date(timeIntervalSince1970: 1000),
                                                 updatedAt: Date(timeIntervalSince1970: 5000)))
        await store.applyRemoteFolder(ChatFolder(id: "new", name: "work",
                                                 createdAt: Date(timeIntervalSince1970: 2000),
                                                 updatedAt: Date(timeIntervalSince1970: 6000)))
        var found = await store.findFolderByName("WORK")
        XCTAssertEqual(found?.id, "old")

        // A folder with a member beats an empty one.
        let s1 = await store.createSession(modelId: "m")
        await store.setFolder("new", forSessions: [s1.id])
        setUpdatedAt("sessions", s1.id, 100)
        found = await store.findFolderByName("work")
        XCTAssertEqual(found?.id, "new")

        // Both with members: newest member activity wins, not folders.updated_at.
        let s2 = await store.createSession(modelId: "m")
        await store.setFolder("old", forSessions: [s2.id])
        setUpdatedAt("sessions", s2.id, 200)
        found = await store.findFolderByName("work")
        XCTAssertEqual(found?.id, "old")
    }

    // MARK: Inbound FolderV2

    func testApplyRemoteFolderIsLastWriterWins() async throws {
        let store = fx.store
        let remote = ChatFolder(id: "rf", name: "Remote", icon: "star", color: "red", origin: "ai",
                                sortIndex: 3, pinnedAt: Date(timeIntervalSince1970: 50), desc: "d",
                                createdAt: Date(timeIntervalSince1970: 10), updatedAt: Date(timeIntervalSince1970: 100))
        await store.applyRemoteFolder(remote)
        let fetchedRow = await store.getFolder("rf")
        var row = try XCTUnwrap(fetchedRow)
        XCTAssertEqual(row.name, "Remote")
        XCTAssertEqual(row.icon, "star")
        XCTAssertEqual(row.color, "red")
        XCTAssertEqual(row.origin, "ai")
        XCTAssertEqual(row.sortIndex, 3)
        XCTAssertEqual(row.pinnedAt?.timeIntervalSince1970, 50)
        XCTAssertEqual(row.desc, "d")
        XCTAssertEqual(row.createdAt.timeIntervalSince1970, 10)
        XCTAssertEqual(row.updatedAt.timeIntervalSince1970, 100)

        var stale = remote
        stale.name = "Stale"
        stale.updatedAt = Date(timeIntervalSince1970: 100)
        await store.applyRemoteFolder(stale)
        let fetchedRow5 = await store.getFolder("rf")
        row = try XCTUnwrap(fetchedRow5)
        XCTAssertEqual(row.name, "Remote", "equal timestamp keeps local")

        var newer = remote
        newer.name = "Newer"
        newer.pinnedAt = nil
        newer.desc = nil
        newer.updatedAt = Date(timeIntervalSince1970: 200)
        await store.applyRemoteFolder(newer)
        let fetchedRow6 = await store.getFolder("rf")
        row = try XCTUnwrap(fetchedRow6)
        XCTAssertEqual(row.name, "Newer")
        XCTAssertNil(row.pinnedAt)
        XCTAssertNil(row.desc)
        XCTAssertEqual(row.updatedAt.timeIntervalSince1970, 200)
    }

    func testApplyRemoteFolderDeletionUnfilesMembersAndTombstones() async throws {
        let store = fx.store
        let f = await store.createFolder(name: "F")
        let s = await store.createSession(modelId: "m")
        await store.setFolder(f.id, forSessions: [s.id])
        await store.applyRemoteFolderDeletion(id: f.id)
        let gone = await store.getFolder(f.id)
        let row = await store.getSession(s.id)
        let tombstoned = await store.isRecentlyDeletedRecord(type: "Folder", id: f.id, remoteUpdatedAt: Date())
        XCTAssertNil(gone)
        XCTAssertNotNil(row)
        XCTAssertNil(row?.folderId)
        XCTAssertTrue(tombstoned)
    }
}
