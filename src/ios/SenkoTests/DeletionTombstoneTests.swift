import XCTest
@testable import Senko

/// Characterisation tests for the recent-delete tombstones (session and
/// per-record), their 30-day prune, and the cloud-deletion queue that
/// `deleteSession` fills.
final class DeletionTombstoneTests: XCTestCase {
    private typealias F = ChatStoreFixtures
    private var fx: ChatStoreFixture!
    private var policy: UploadPolicyOverride!

    override func setUp() async throws {
        policy = UploadPolicyOverride()
        fx = ChatStoreFixture()
    }

    override func tearDown() async throws {
        await fx.tearDown()
        fx = nil
        policy.restore()
    }

    // MARK: Session tombstones

    func testSessionTombstoneRoundTripAndSkewSlack() async throws {
        let store = fx.store
        var at = await store.deletedSessionTombstone("s")
        XCTAssertNil(at)
        var blocked = await store.isResurrectionOfDeleted("s", remoteUpdatedAt: .distantPast)
        XCTAssertFalse(blocked, "no tombstone, nothing blocked")

        await store.recordDeletedSessionTombstone("s", at: Date(timeIntervalSince1970: 1000))
        at = await store.deletedSessionTombstone("s")
        XCTAssertEqual(at?.timeIntervalSince1970, 1000)
        blocked = await store.isResurrectionOfDeleted("s", remoteUpdatedAt: Date(timeIntervalSince1970: 1005))
        XCTAssertTrue(blocked)
        blocked = await store.isResurrectionOfDeleted("s", remoteUpdatedAt: Date(timeIntervalSince1970: 1005.001))
        XCTAssertFalse(blocked)

        // Re-recording replaces the timestamp.
        await store.recordDeletedSessionTombstone("s", at: Date(timeIntervalSince1970: 2000))
        at = await store.deletedSessionTombstone("s")
        XCTAssertEqual(at?.timeIntervalSince1970, 2000)
        XCTAssertEqual(fx.scalar("SELECT COUNT(*) FROM deleted_session_tombstones"), "1")

        let before = Date().timeIntervalSince1970
        await store.recordDeletedSessionTombstone("now")
        at = await store.deletedSessionTombstone("now")
        XCTAssertGreaterThanOrEqual(at?.timeIntervalSince1970 ?? 0, before)
    }

    func testRecordTombstonesAreKeyedByTypeAndId() async throws {
        let store = fx.store
        await store.recordDeletedRecordTombstone(type: "Skill", id: "x", at: Date(timeIntervalSince1970: 500))
        var hit = await store.isRecentlyDeletedRecord(type: "Skill", id: "x", remoteUpdatedAt: Date(timeIntervalSince1970: 505))
        XCTAssertTrue(hit)
        hit = await store.isRecentlyDeletedRecord(type: "Skill", id: "x", remoteUpdatedAt: Date(timeIntervalSince1970: 506))
        XCTAssertFalse(hit)
        hit = await store.isRecentlyDeletedRecord(type: "EnvVarItem", id: "x", remoteUpdatedAt: .distantPast)
        XCTAssertFalse(hit, "another type with the same id is unaffected")
        let sessionSide = await store.deletedSessionTombstone("x")
        XCTAssertNil(sessionSide)

        await store.recordDeletedRecordTombstone(type: "Skill", id: "x", at: Date(timeIntervalSince1970: 900))
        hit = await store.isRecentlyDeletedRecord(type: "Skill", id: "x", remoteUpdatedAt: Date(timeIntervalSince1970: 800))
        XCTAssertTrue(hit)
        XCTAssertEqual(fx.scalar("SELECT COUNT(*) FROM deleted_record_tombstones"), "1")
    }

    func testTombstonesOlderThanThirtyDaysArePrunedOnOpen() async throws {
        let store = fx.store
        let now = Date().timeIntervalSince1970
        let day = 86_400.0
        await store.recordDeletedSessionTombstone("old", at: Date(timeIntervalSince1970: now - 30 * day - 60))
        await store.recordDeletedSessionTombstone("young", at: Date(timeIntervalSince1970: now - 30 * day + 3600))
        await store.recordDeletedRecordTombstone(type: "Folder", id: "old", at: Date(timeIntervalSince1970: now - 45 * day))
        await store.recordDeletedRecordTombstone(type: "Folder", id: "young", at: Date(timeIntervalSince1970: now - day))

        // Nothing is pruned until the schema pass runs again.
        XCTAssertEqual(fx.scalar("SELECT COUNT(*) FROM deleted_session_tombstones"), "2")
        await store.reloadDatabase()
        XCTAssertEqual(fx.rows("SELECT session_id FROM deleted_session_tombstones"), [["young"]])
        XCTAssertEqual(fx.rows("SELECT record_id FROM deleted_record_tombstones"), [["young"]])
    }

    func testClearRestoreTombstoneClearsBothTablesById() async throws {
        let store = fx.store
        await store.recordDeletedSessionTombstone("s")
        await store.recordDeletedRecordTombstone(type: "CompactMarker", id: "s")
        await store.recordDeletedRecordTombstone(type: "Folder", id: "s")
        await store.recordDeletedRecordTombstone(type: "Folder", id: "other")
        await store.recordDeletedSessionTombstone("busy")

        await store.clearRestoreTombstone(sessionId: "s")
        let session = await store.deletedSessionTombstone("s")
        XCTAssertNil(session)
        XCTAssertEqual(fx.rows("SELECT record_id FROM deleted_record_tombstones"), [["other"]])

        await MainActor.run { SessionActivityTracker.shared.setActive("busy", source: "test") }
        await store.clearRestoreTombstone(sessionId: "busy")
        await MainActor.run { SessionActivityTracker.shared.setInactive("busy", source: "test") }
        let busy = await store.deletedSessionTombstone("busy")
        XCTAssertNotNil(busy, "a running session's tombstone is left alone")
    }

    // MARK: Cloud-deletion queue

    func testDeleteSessionQueuesEveryChildAndWorkspaceFile() async throws {
        await fx.enableDirtyTracking()
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        let other = await store.createSession(modelId: "m")
        await store.appendMessages([F.text(s.id, .user, "a", at: 1, id: "m1"), F.text(s.id, .user, "b", at: 2, id: "m2")])
        await store.appendMessage(F.text(other.id, .user, "x", at: 1, id: "keep"))
        await store.insertCompactMarker(F.marker(s.id, id: "c1", createdAt: 3))
        let dir = fx.mediaRoot.appendingPathComponent(s.id, isDirectory: true)
        for path in ["workspace/notes.txt", "workspace/deep/x.md", "attachments/a.png", "workspace/.hidden"] {
            let url = dir.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: url)
        }
        fx.exec("DELETE FROM sync_dirty_records")

        await store.deleteSession(s.id)
        XCTAssertEqual(fx.dirtyRows(), [
            "CompactMarkerV2|c1|delete",
            "MessageV2|m1|delete", "MessageV2|m2|delete",
            "SessionFileV2|\(s.id):attachments/a.png|delete",
            "SessionFileV2|\(s.id):workspace/deep/x.md|delete",
            "SessionFileV2|\(s.id):workspace/notes.txt|delete",
            "SessionV2|\(s.id)|delete",
        ])
        let markerTomb = await store.isRecentlyDeletedRecord(type: "CompactMarker", id: "c1", remoteUpdatedAt: Date())
        XCTAssertTrue(markerTomb)
        let sessionTomb = await store.deletedSessionTombstone(s.id)
        XCTAssertNotNil(sessionTomb)
    }

    func testDeleteSessionWithoutSyncQueuesNothingButStillTombstones() async throws {
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        await store.appendMessage(F.text(s.id, .user, "a", at: 1, id: "m1"))
        await store.deleteSession(s.id)
        XCTAssertEqual(fx.dirtyRows(), [])
        let tomb = await store.deletedSessionTombstone(s.id)
        XCTAssertNotNil(tomb)
    }

    func testMarkSessionFileForCloudDeletionGuards() async throws {
        let bareStore = fx.store
        await bareStore.reloadDatabase()
        await bareStore.markSessionFileForCloudDeletion(sessionId: "s", relPath: "workspace/a")
        XCTAssertEqual(fx.dirtyRows(), [], "no zone")

        await fx.enableDirtyTracking()
        let store = fx.store
        await store.markSessionFileForCloudDeletion(sessionId: "", relPath: "workspace/a")
        await store.markSessionFileForCloudDeletion(sessionId: "s", relPath: "")
        await store.markSessionFileForCloudDeletion(sessionId: "s", relPath: "workspace/a")
        XCTAssertEqual(fx.dirtyRows(), ["SessionFileV2|s:workspace/a|delete"])

        UploadPolicy.setEnabled(.sessionFiles, false)
        await store.markSessionFileForCloudDeletion(sessionId: "s", relPath: "workspace/b")
        XCTAssertEqual(fx.dirtyRows().count, 1)
    }
}
