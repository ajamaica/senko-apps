import XCTest
@testable import Senko

/// Characterisation tests for ChatStore's compact markers: add, list, latest,
/// rewrite, revert (delete) and the inbound merge.
final class ChatStoreCompactMarkerTests: XCTestCase {
    private typealias F = ChatStoreFixtures
    private var fx: ChatStoreFixture!

    override func setUp() async throws {
        fx = ChatStoreFixture()
    }

    override func tearDown() async throws {
        await fx.tearDown()
        fx = nil
    }

    private func assertSame(_ a: CompactMarker?, _ b: CompactMarker, file: StaticString = #filePath, line: UInt = #line) {
        guard let a else { return XCTFail("missing marker \(b.id)", file: file, line: line) }
        XCTAssertEqual(a.id, b.id, file: file, line: line)
        XCTAssertEqual(a.sessionId, b.sessionId, file: file, line: line)
        XCTAssertEqual(a.summary, b.summary, file: file, line: line)
        XCTAssertEqual(a.firstKeptSortOrder, b.firstKeptSortOrder, file: file, line: line)
        XCTAssertEqual(a.compactedCount, b.compactedCount, file: file, line: line)
        XCTAssertEqual(a.createdAt, b.createdAt, file: file, line: line)
        XCTAssertEqual(a.uiBoundarySortOrder, b.uiBoundarySortOrder, file: file, line: line)
        XCTAssertEqual(a.boundaryMessageId, b.boundaryMessageId, file: file, line: line)
        XCTAssertEqual(a.firstKeptMessageId, b.firstKeptMessageId, file: file, line: line)
        XCTAssertEqual(a.lastCompactedMessageId, b.lastCompactedMessageId, file: file, line: line)
        XCTAssertEqual(a.version, b.version, file: file, line: line)
    }

    func testInsertAndReadBackEveryField() async throws {
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        let full = F.marker(s.id, id: "full", summary: "it's a \"summary\"", firstKeptSortOrder: 7, compactedCount: 6,
                            createdAt: 1000.5, uiBoundarySortOrder: 8, boundaryMessageId: "b",
                            firstKeptMessageId: "fk", lastCompactedMessageId: "lc", version: 2)
        let bare = F.marker(s.id, id: "bare", createdAt: 900)
        await store.insertCompactMarker(full)
        await store.insertCompactMarker(bare)

        let gotFull = await store.getCompactMarker(id: "full")
        let gotBare = await store.getCompactMarker(id: "bare")
        let missing = await store.getCompactMarker(id: "missing")
        assertSame(gotFull, full)
        assertSame(gotBare, bare)
        XCTAssertNil(missing)
        XCTAssertNil(fx.scalar("SELECT ui_boundary_sort_order FROM compact_markers WHERE id = 'bare'"))
    }

    func testListIsAscendingAndLatestIsNewest() async throws {
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        let other = await store.createSession(modelId: "m")
        await store.insertCompactMarker(F.marker(s.id, id: "b", createdAt: 200))
        await store.insertCompactMarker(F.marker(s.id, id: "c", createdAt: 300))
        await store.insertCompactMarker(F.marker(s.id, id: "a", createdAt: 100))
        await store.insertCompactMarker(F.marker(other.id, id: "x", createdAt: 999))

        let ids = await store.compactMarkers(sessionId: s.id).map(\.id)
        XCTAssertEqual(ids, ["a", "b", "c"])
        let latest = await store.latestCompactMarker(sessionId: s.id)
        XCTAssertEqual(latest?.id, "c")
        let none = await store.latestCompactMarker(sessionId: "none")
        XCTAssertNil(none)
        let empty = await store.compactMarkers(sessionId: "none")
        XCTAssertTrue(empty.isEmpty)
    }

    func testUpdateReplacesInPlace() async throws {
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        await store.insertCompactMarker(F.marker(s.id, id: "m", summary: "old", createdAt: 100, firstKeptMessageId: "x"))
        let healed = F.marker(s.id, id: "m", summary: "new", compactedCount: 3, createdAt: 100,
                              lastCompactedMessageId: "anchor", version: 2)
        await store.updateCompactMarker(healed)
        let all = await store.compactMarkers(sessionId: s.id)
        XCTAssertEqual(all.count, 1)
        assertSame(all.first, healed)
    }

    func testRevertDeletesOneMarker() async throws {
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        await store.insertCompactMarker(F.marker(s.id, id: "keep", createdAt: 100))
        await store.insertCompactMarker(F.marker(s.id, id: "revert", createdAt: 200))

        var removed = await store.deleteCompactMarker(id: "revert")
        XCTAssertTrue(removed)
        removed = await store.deleteCompactMarker(id: "revert")
        XCTAssertFalse(removed)
        let ids = await store.compactMarkers(sessionId: s.id).map(\.id)
        XCTAssertEqual(ids, ["keep"])
        let latest = await store.latestCompactMarker(sessionId: s.id)
        XCTAssertEqual(latest?.id, "keep")

        removed = await store.deleteLocalCompactMarker(id: "keep")
        XCTAssertTrue(removed)
        removed = await store.deleteLocalCompactMarker(id: "keep")
        XCTAssertFalse(removed)
    }

    func testDeleteAllForSession() async throws {
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        let other = await store.createSession(modelId: "m")
        await store.insertCompactMarker(F.marker(s.id, id: "a", createdAt: 1))
        await store.insertCompactMarker(F.marker(s.id, id: "b", createdAt: 2))
        await store.insertCompactMarker(F.marker(other.id, id: "o", createdAt: 3))
        await store.deleteCompactMarkers(sessionId: s.id)
        let mine = await store.compactMarkers(sessionId: s.id)
        let theirs = await store.compactMarkers(sessionId: other.id)
        XCTAssertTrue(mine.isEmpty)
        XCTAssertEqual(theirs.map(\.id), ["o"])
    }

    func testMarkerWritesQueueSyncRecordsAndRevertTombstones() async throws {
        try XCTSkipUnless(UploadPolicy.allowsRecordType("CompactMarker"))
        await fx.enableDirtyTracking()
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        await store.insertCompactMarker(F.marker(s.id, id: "a", createdAt: 1))
        await store.insertCompactMarker(F.marker(s.id, id: "b", createdAt: 2))
        XCTAssertEqual(fx.dirtyRows(), ["CompactMarkerV2|a|upsert", "CompactMarkerV2|b|upsert"])

        _ = await store.deleteCompactMarker(id: "a")
        XCTAssertEqual(fx.dirtyRows(), ["CompactMarkerV2|a|delete", "CompactMarkerV2|b|upsert"])
        var tombstoned = await store.isRecentlyDeletedRecord(type: "CompactMarker", id: "a", remoteUpdatedAt: Date())
        XCTAssertTrue(tombstoned)

        fx.exec("DELETE FROM sync_dirty_records")
        _ = await store.deleteLocalCompactMarker(id: "b")
        XCTAssertEqual(fx.dirtyRows(), [], "local-only delete queues nothing")
        tombstoned = await store.isRecentlyDeletedRecord(type: "CompactMarker", id: "b", remoteUpdatedAt: Date())
        XCTAssertFalse(tombstoned)

        await store.insertCompactMarker(F.marker(s.id, id: "c", createdAt: 3))
        fx.exec("DELETE FROM sync_dirty_records")
        await store.deleteCompactMarkers(sessionId: s.id)
        XCTAssertEqual(fx.dirtyRows(), ["CompactMarkerV2|c|delete"])
    }

    func testMergeRemoteMarkerRules() async throws {
        let store = fx.store
        let s = await store.createSession(modelId: "m")

        // Unknown session: ignored.
        await store.mergeRemoteCompactMarker(F.marker("no-session", id: "orphan", createdAt: 1))
        var orphan = await store.getCompactMarker(id: "orphan")
        XCTAssertNil(orphan)

        // New marker: inserted.
        await store.mergeRemoteCompactMarker(F.marker(s.id, id: "r", summary: "v1", createdAt: 100))
        var got = await store.getCompactMarker(id: "r")
        XCTAssertEqual(got?.summary, "v1")

        // Same or older createdAt: local kept.
        await store.mergeRemoteCompactMarker(F.marker(s.id, id: "r", summary: "same", createdAt: 100))
        await store.mergeRemoteCompactMarker(F.marker(s.id, id: "r", summary: "older", createdAt: 50))
        got = await store.getCompactMarker(id: "r")
        XCTAssertEqual(got?.summary, "v1")

        // Strictly newer: replaced.
        await store.mergeRemoteCompactMarker(F.marker(s.id, id: "r", summary: "v2", createdAt: 200,
                                                      lastCompactedMessageId: "lc", version: 2))
        got = await store.getCompactMarker(id: "r")
        XCTAssertEqual(got?.summary, "v2")
        XCTAssertEqual(got?.version, 2)
        let count = await store.compactMarkers(sessionId: s.id).count
        XCTAssertEqual(count, 1)

        // A marker deleted here is not resurrected by an older remote copy.
        await store.recordDeletedRecordTombstone(type: "CompactMarker", id: "gone")
        await store.mergeRemoteCompactMarker(F.marker(s.id, id: "gone", createdAt: 10))
        orphan = await store.getCompactMarker(id: "gone")
        XCTAssertNil(orphan)
    }
}
