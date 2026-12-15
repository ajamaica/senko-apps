import XCTest
@testable import Senko

/// Characterisation tests for ChatStore's session repair (sort-order rewrite
/// and legacy marker upgrade), the interrupted-tail view of a repaired
/// session, and the start-up purge of unusable (NULL/empty id) rows.
final class ChatStoreRepairTests: XCTestCase {
    private typealias F = ChatStoreFixtures
    private var fx: ChatStoreFixture!

    override func setUp() async throws {
        fx = ChatStoreFixture()
    }

    override func tearDown() async throws {
        await fx.tearDown()
        fx = nil
    }

    private func sortOrders(_ sid: String) -> [String] {
        fx.rows("SELECT id || ':' || sort_order FROM messages WHERE session_id = '\(sid)' ORDER BY created_at, id")
            .map { $0[0] ?? "" }
    }

    func testHealthySessionIsLeftAlone() async throws {
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        await store.appendMessages([F.text(s.id, .user, "a", at: 1, id: "a"), F.text(s.id, .assistant, "b", at: 2, id: "b")])
        await store.insertCompactMarker(F.marker(s.id, id: "v2", createdAt: 3, lastCompactedMessageId: "a", version: 2))
        let ifNeeded = await store.repairSessionIfNeeded(sessionId: s.id)
        XCTAssertEqual(ifNeeded.sortOrderFixed, 0)
        XCTAssertEqual(ifNeeded.markersUpgraded, 0)
        XCTAssertFalse(ifNeeded.hadAnomaly)
        let forced = await store.repairSession(sessionId: s.id)
        XCTAssertFalse(forced.hadAnomaly)
        XCTAssertEqual(sortOrders(s.id), ["a:0", "b:1"])
    }

    func testDuplicateSortOrdersAreRewrittenDense() async throws {
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        await store.appendMessages([
            F.text(s.id, .user, "a", at: 1, id: "a"),
            F.text(s.id, .assistant, "b", at: 2, id: "b"),
            F.text(s.id, .user, "c", at: 2, id: "c"),
        ])
        fx.exec("UPDATE messages SET sort_order = 0")
        let report = await store.repairSessionIfNeeded(sessionId: s.id)
        XCTAssertEqual(report.sortOrderFixed, 2)
        XCTAssertEqual(report.markersUpgraded, 0)
        XCTAssertTrue(report.hadAnomaly)
        XCTAssertEqual(sortOrders(s.id), ["a:0", "b:1", "c:2"], "canonical (created_at, id) order")
    }

    func testRankInversionIsRepairedByCreatedAt() async throws {
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        await store.appendMessages([F.text(s.id, .user, "late", at: 9, id: "late"),
                                    F.text(s.id, .user, "early", at: 1, id: "early")])
        XCTAssertEqual(sortOrders(s.id), ["early:1", "late:0"])
        let report = await store.repairSessionIfNeeded(sessionId: s.id)
        XCTAssertEqual(report.sortOrderFixed, 2)
        let ids = await store.loadMessages(sessionId: s.id).map(\.id)
        XCTAssertEqual(ids, ["early", "late"])
    }

    func testLegacyMarkersAreUpgradedAndCompactAllMarkersAreNot() async throws {
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        await store.appendMessages((0..<3).map { F.text(s.id, .user, "\($0)", at: Double($0 + 1), id: "m\($0)") })
        await store.insertCompactMarker(F.marker(s.id, id: "legacy", firstKeptSortOrder: 1, createdAt: 10))
        await store.insertCompactMarker(F.marker(s.id, id: "dangling", firstKeptSortOrder: 99, createdAt: 11))
        await store.insertCompactMarker(F.marker(s.id, id: "compactAll", firstKeptSortOrder: 3, createdAt: 12,
                                                 lastCompactedMessageId: "m2"))

        let report = await store.repairSessionIfNeeded(sessionId: s.id)
        XCTAssertEqual(report.sortOrderFixed, 0)
        XCTAssertEqual(report.markersUpgraded, 1)
        let legacy = await store.getCompactMarker(id: "legacy")
        let dangling = await store.getCompactMarker(id: "dangling")
        let compactAll = await store.getCompactMarker(id: "compactAll")
        XCTAssertEqual(legacy?.firstKeptMessageId, "m1")
        XCTAssertNil(dangling?.firstKeptMessageId, "no row at that sort order → left as is")
        XCTAssertNil(compactAll?.firstKeptMessageId)
        XCTAssertEqual(compactAll?.lastCompactedMessageId, "m2")
    }

    func testLegacyMarkerFallsBackToPreRewriteSortOrder() async throws {
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        await store.appendMessages((0..<3).map { F.text(s.id, .user, "\($0)", at: Double($0 + 1), id: "m\($0)") })
        // Sparse sort orders 10/20/30; the legacy marker points at the old 20.
        fx.exec("UPDATE messages SET sort_order = (sort_order + 1) * 10")
        await store.insertCompactMarker(F.marker(s.id, id: "legacy", firstKeptSortOrder: 20, createdAt: 10))
        let report = await store.repairSession(sessionId: s.id)
        XCTAssertEqual(report.sortOrderFixed, 3)
        XCTAssertEqual(report.markersUpgraded, 1)
        let legacy = await store.getCompactMarker(id: "legacy")
        XCTAssertEqual(legacy?.firstKeptMessageId, "m1")
        XCTAssertEqual(sortOrders(s.id), ["m0:0", "m1:1", "m2:2"])
    }

    func testRepairChangesWhichRowIsTheInterruptedTail() async throws {
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        // The pending tool call was written last but sorts first.
        await store.appendMessages([
            F.message(s.id, .assistant, [F.toolUse("shell_execute", "{}")], at: 5, id: "tool"),
            F.text(s.id, .user, "question", at: 1, id: "question"),
        ])
        var interrupted = await store.interruptedSessionsWithTailDate()
        XCTAssertNil(interrupted[s.id], "tail by sort_order is the user question")
        _ = await store.repairSessionIfNeeded(sessionId: s.id)
        interrupted = await store.interruptedSessionsWithTailDate()
        XCTAssertEqual(interrupted[s.id], Date(timeIntervalSince1970: 5))
    }

    // MARK: Unusable rows

    func testRowsWithoutAnIdAreSkippedThenPurgedOnReopen() async throws {
        let store = fx.store
        let good = await store.createSession(modelId: "m", title: "good")
        await store.appendMessage(F.text(good.id, .user, "kept", at: 1))
        fx.exec("""
            INSERT INTO sessions (id, title, model_id, created_at, updated_at) VALUES ('', 'empty', 'm', 1, 1);
            INSERT INTO sessions (id, title, model_id, created_at, updated_at) VALUES (NULL, 'null', 'm', 1, 1);
            INSERT INTO messages (id, session_id, role, parts_json, created_at, sort_order)
                VALUES ('blank-child', '', 'user', '[]', 1, 0);
            INSERT INTO messages (id, session_id, role, parts_json, created_at, sort_order)
                VALUES ('ghost-child', 'ghost', 'user', '[]', 1, 0);
            """)
        await store.invalidateSessionListCache()
        let listed = await store.listSessions().map(\.id)
        XCTAssertEqual(listed, [good.id], "NULL/empty ids are skipped, not surfaced")
        var count = await store.sessionCount()
        XCTAssertEqual(count, 3)

        await store.reloadDatabase()
        count = await store.sessionCount()
        XCTAssertEqual(count, 1)
        XCTAssertEqual(fx.scalar("SELECT COUNT(*) FROM messages WHERE id = 'blank-child'"), "0")
        XCTAssertEqual(fx.scalar("SELECT COUNT(*) FROM messages WHERE id = 'ghost-child'"), "1",
                       "children of a missing (but non-empty) session id are not purged")
        let kept = await store.messageCount(sessionId: good.id)
        XCTAssertEqual(kept, 1)
    }
}
