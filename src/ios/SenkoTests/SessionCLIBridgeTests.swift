import Foundation
import XCTest
@testable import Senko

@MainActor
final class SessionCLIBridgeTests: XCTestCase {
    private var fx: ChatStoreFixture!
    private var savedZone: TimeZone!
    private let time = Date(timeIntervalSince1970: 1_762_182_300)

    override func setUp() async throws {
        savedZone = NSTimeZone.default
        NSTimeZone.default = TimeZone(secondsFromGMT: 0)!
        fx = ChatStoreFixture()
    }

    override func tearDown() async throws {
        let store = fx.store
        let root = fx.root
        fx = nil
        await store.closeDatabase()
        try? FileManager.default.removeItem(at: root)
        NSTimeZone.default = savedZone
    }

    private func list(ids: [String]? = nil, keywords: [String]? = nil, start: Date? = nil, end: Date? = nil, limit: Int = 50) async -> [String: Any] {
        await SessionsOffloadBridge.querySessions(sessionIds: ids, keywords: keywords, startDate: start, endDate: end, limit: limit, store: fx.store).object
    }

    private func page(_ id: String, offset: Int = 0, limit: Int = 50, full: Bool = false, start: Date? = nil, end: Date? = nil) async -> [String: Any] {
        await SessionsOffloadBridge.loadMessages(sessionId: id, offset: offset, limit: limit, full: full, startDate: start, endDate: end, store: fx.store).object
    }

    private func stamp(_ id: String, at value: TimeInterval? = nil) {
        let value = value ?? time.timeIntervalSince1970
        fx.exec("UPDATE sessions SET created_at = \(value), updated_at = \(value) WHERE id = '\(id)'")
    }

    func testEmptyListAndUnknownMessagePage() async {
        let empty = await list()
        XCTAssertEqual(empty as NSDictionary, ["count": 0, "sessions": []] as NSDictionary)
        let missing = await page("missing", offset: 3, limit: 7)
        XCTAssertEqual(missing as NSDictionary, ["session_id": "missing", "offset": 3, "limit": 7, "full": false,
            "max_chars": 1000, "total": 0, "count": 0, "messages": []] as NSDictionary)
    }

    func testListMetadataPresencePreviewAndLocalDate() async throws {
        let session = await fx.store.createSession(modelId: "model", title: "Trip", source: "cli")
        await fx.store.appendMessages([
            ChatStoreFixtures.text(session.id, .user, String(repeating: "x", count: 100), at: time.timeIntervalSince1970),
            ChatStoreFixtures.text(session.id, .assistant, "Sure", at: time.timeIntervalSince1970 + 1),
        ])
        stamp(session.id)
        let result = await list()
        let rows = try XCTUnwrap(result["sessions"] as? [[String: Any]])
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0] as NSDictionary, ["session_id": session.id, "title": "Trip", "source": "cli",
            "started_at": "2025-11-03 15:05", "last_active": "2025-11-03 15:05", "message_count": 2,
            "preview": String(repeating: "x", count: 60)] as NSDictionary)
    }

    func testListOmitsNullButRetainsEmptyTitle() async throws {
        let absent = await fx.store.createSession(modelId: "model")
        let empty = await fx.store.createSession(modelId: "model", title: "")
        stamp(absent.id, at: 1); stamp(empty.id, at: 2)
        let result = await list()
        let rows = try XCTUnwrap(result["sessions"] as? [[String: Any]])
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[0]["title"] as? String, "")
        XCTAssertNil(rows[1]["title"])
        XCTAssertNil(rows[1]["preview"])
        XCTAssertNil(rows[1]["source"])
        XCTAssertEqual(rows[1]["message_count"] as? Int, 0)
    }

    func testListDelegatesKeywordIDsOrderAndInclusiveRange() async throws {
        let first = await fx.store.createSession(modelId: "m", title: "Trip")
        let second = await fx.store.createSession(modelId: "m", title: "Other")
        await fx.store.appendMessage(ChatStoreFixtures.text(first.id, .user, "Oaxaca", at: 1))
        stamp(first.id, at: 100); stamp(second.id, at: 200)
        let latest = await list(limit: 1)
        XCTAssertEqual((latest["sessions"] as? [[String: Any]])?.first?["session_id"] as? String, second.id)
        let match = await list(ids: [first.id, "missing"], keywords: ["trip", "oaxaca"], start: Date(timeIntervalSince1970: 100), end: Date(timeIntervalSince1970: 100))
        XCTAssertEqual(match["count"] as? Int, 1)
        let excluded = await list(ids: [first.id], end: Date(timeIntervalSince1970: 99))
        XCTAssertEqual(excluded["count"] as? Int, 0)
    }

    func testSearchUsesStoredIDsAndUntitledFallback() async throws {
        let session = await fx.store.createSession(modelId: "m", title: "")
        await fx.store.appendMessage(ChatStoreFixtures.text(session.id, .user, "Oaxaca trip", at: time.timeIntervalSince1970, id: "stored-user"))
        let result = await SessionsOffloadBridge.searchMessages(sessionIds: [session.id], keywords: ["oaxaca"], startDate: nil, endDate: nil, limit: 50, store: fx.store).object
        let rows = try XCTUnwrap(result["messages"] as? [[String: Any]])
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0] as NSDictionary, ["session_id": session.id, "session_title": "Untitled", "message_id": "stored-user",
            "role": "user", "created_at": "2025-11-03 15:05", "snippet": "Oaxaca trip"] as NSDictionary)
    }

    func testMessageCapsAndTruncatedKeyPresence() async throws {
        let session = await fx.store.createSession(modelId: "m")
        await fx.store.appendMessage(ChatStoreFixtures.text(session.id, .user, String(repeating: "a", count: 1500), id: "message"))
        let clipped = await page(session.id)
        let row = try XCTUnwrap((clipped["messages"] as? [[String: Any]])?.first)
        XCTAssertEqual((row["text"] as? String)?.count, 1000)
        XCTAssertEqual(row["truncated"] as? Bool, true)
        let full = await page(session.id, full: true)
        let fullRow = try XCTUnwrap((full["messages"] as? [[String: Any]])?.first)
        XCTAssertEqual((fullRow["text"] as? String)?.count, 1500)
        XCTAssertNil(fullRow["truncated"])
        XCTAssertEqual(full["max_chars"] as? Int, 50_000)
    }

    func testFullCapCountsCharacters() async throws {
        let session = await fx.store.createSession(modelId: "m")
        await fx.store.appendMessage(ChatStoreFixtures.text(session.id, .user, String(repeating: "🐈", count: 60_000)))
        let result = await page(session.id, full: true)
        let row = try XCTUnwrap((result["messages"] as? [[String: Any]])?.first)
        XCTAssertEqual((row["text"] as? String)?.count, 50_000)
        XCTAssertEqual(row["truncated"] as? Bool, true)
    }

    func testPagingAndInclusiveDatesPreserveStoredRowOrder() async throws {
        let session = await fx.store.createSession(modelId: "m")
        await fx.store.appendMessages([
            ChatStoreFixtures.text(session.id, .user, "one", at: 1, id: "u"),
            ChatStoreFixtures.text(session.id, .assistant, "two", at: 2, id: "middle"),
            ChatStoreFixtures.text(session.id, .assistant, "three", at: 3, id: "a"),
        ])
        let first = await page(session.id, limit: 2)
        XCTAssertEqual(first["total"] as? Int, 3)
        XCTAssertEqual(first["count"] as? Int, 2)
        XCTAssertEqual((first["messages"] as? [[String: Any]])?.first?["message_id"] as? String, "u")
        let second = await page(session.id, offset: 2, limit: 2)
        XCTAssertEqual((second["messages"] as? [[String: Any]])?.first?["message_id"] as? String, "a")
        let filtered = await page(session.id, start: Date(timeIntervalSince1970: 3), end: Date(timeIntervalSince1970: 3))
        XCTAssertEqual(filtered["total"] as? Int, 1)
        XCTAssertEqual(filtered["count"] as? Int, 1)
    }

    func testToolOnlyRowsKeepTheOwnedStoresSummary() async throws {
        let session = await fx.store.createSession(modelId: "m")
        await fx.store.appendMessage(ChatStoreFixtures.message(session.id, .assistant, [ChatStoreFixtures.toolUse("terminal", "{}")], id: "tool-row"))
        let result = await page(session.id)
        XCTAssertEqual(result["total"] as? Int, 1)
        XCTAssertEqual(result["count"] as? Int, 1)
        let row = try XCTUnwrap((result["messages"] as? [[String: Any]])?.first)
        XCTAssertEqual(row["message_id"] as? String, "tool-row")
        XCTAssertFalse((row["text"] as? String ?? "").isEmpty)
    }

    func testMissingOpenAndStatusKeepDifferentErrorShapes() async {
        let open = await SessionsOffloadBridge.openSession(sessionId: "missing", store: fx.store).object
        XCTAssertEqual(open as NSDictionary, ["ok": false, "action": "open", "error": "session_not_found", "session_id": "missing"] as NSDictionary)
        let status = await SessionsOffloadBridge.getSessionStatus(sessionId: "missing", store: fx.store).object
        XCTAssertEqual(status as NSDictionary, ["ok": false, "error": "session_not_found", "session_id": "missing"] as NSDictionary)
    }

    func testOpenPostsStoredIDAndStatusRetainsNestedData() async throws {
        let session = await fx.store.createSession(modelId: "stored-model", title: "Trip")
        stamp(session.id)
        let notification = expectation(forNotification: .openSessionFromIntent, object: nil) { $0.userInfo?["sessionId"] as? String == session.id }
        let open = await SessionsOffloadBridge.openSession(sessionId: session.id, store: fx.store)
        XCTAssertEqual(open.object as NSDictionary, ["ok": true, "action": "open", "session_id": session.id, "title": "Trip"] as NSDictionary)
        await fulfillment(of: [notification], timeout: 1)
        let status = await SessionsOffloadBridge.getSessionStatus(sessionId: session.id, store: fx.store).object
        let data = try XCTUnwrap(status["data"] as? [String: Any])
        XCTAssertEqual(status["action"] as? String, "status")
        XCTAssertEqual(data as NSDictionary, ["session_id": session.id, "title": "Trip", "model_name": "stored-model",
            "is_running": false, "last_message": "", "last_tool": "", "updated_at": "2025-11-03 15:05"] as NSDictionary)
    }

    func testRetryMapsStoredIDsWithoutOverflowingSQLiteLimit() async throws {
        let session = await fx.store.createSession(modelId: "m")
        await fx.store.appendMessages([
            ChatStoreFixtures.text(session.id, .user, "one", id: "Stored-First"),
            ChatStoreFixtures.text(session.id, .assistant, "reply", id: "assistant"),
            ChatStoreFixtures.text(session.id, .user, "two", id: "Stored-Second"),
        ])
        let vm = AIChatViewModel()
        let first = ChatMessage(role: .user, content: "one"), second = ChatMessage(role: .user, content: "two")
        vm.messages = [first, ChatMessage(role: .assistant, content: "reply"), second]
        let stored = await SessionsOffloadBridge.retryTarget("stored-first", in: vm, sessionID: session.id, store: fx.store)
        XCTAssertEqual(stored?.0.id, first.id)
        XCTAssertEqual(stored?.1, "Stored-First")
        let bubble = await SessionsOffloadBridge.retryTarget(second.id.uuidString.lowercased(), in: vm, sessionID: session.id, store: fx.store)
        XCTAssertEqual(bubble?.0.id, second.id)
        XCTAssertEqual(bubble?.1, second.id.uuidString)
        let last = await SessionsOffloadBridge.retryTarget(nil, in: vm, sessionID: session.id, store: fx.store)
        XCTAssertEqual(last?.1, "Stored-Second")
        let wrongRole = await SessionsOffloadBridge.retryTarget("assistant", in: vm, sessionID: session.id, store: fx.store)
        XCTAssertNil(wrongRole)
    }

    func testRetryMappingRejectsMismatchAndExcludesQueuedBubbles() async {
        let session = await fx.store.createSession(modelId: "m")
        await fx.store.appendMessage(ChatStoreFixtures.text(session.id, .user, "one", id: "stored"))
        let vm = AIChatViewModel()
        let first = ChatMessage(role: .user, content: "one")
        vm.messages = [first, ChatMessage(role: .user, content: "queued", isQueued: true)]
        let matched = await SessionsOffloadBridge.retryTarget("stored", in: vm, sessionID: session.id, store: fx.store)
        XCTAssertEqual(matched?.0.id, first.id)
        vm.messages.append(ChatMessage(role: .user, content: "unmatched"))
        let refused = await SessionsOffloadBridge.retryTarget("stored", in: vm, sessionID: session.id, store: fx.store)
        XCTAssertNil(refused)
    }
}
