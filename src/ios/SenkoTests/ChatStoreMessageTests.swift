import XCTest
@testable import Senko

/// Characterisation tests for ChatStore's message rows: append/load round
/// trips, sort order, in-place edits, truncation, pruning, the
/// interrupted-tail scan and usage statistics.
final class ChatStoreMessageTests: XCTestCase {
    private typealias F = ChatStoreFixtures
    private var fx: ChatStoreFixture!

    override func setUp() async throws {
        fx = ChatStoreFixture()
    }

    override func tearDown() async throws {
        await fx.tearDown()
        fx = nil
    }

    // MARK: Append / load

    func testAppendLoadRoundTripKeepsEveryColumn() async throws {
        let store = fx.store
        let s = await store.createSession(modelId: "session-model")
        var msg = RawMessage(id: "m1", sessionId: s.id, role: .assistant,
                             parts: [.text("answer"), F.toolUse("file_read", #"{"path":"/a"}"#)],
                             createdAt: Date(timeIntervalSince1970: 1_700_000_000.25),
                             tokenUsage: StoredTokenUsage(inputTokens: 10, outputTokens: 20, cacheCreationTokens: 3,
                                                          cacheReadTokens: 4, latestContextTokens: 99),
                             reasoningContent: "thinking", streamInterruptCount: 2)
        msg.errorInfo = "network"
        msg.modelId = "served-model"
        msg.modelDisplayName = "Served Model"
        msg.providerType = "openAI"
        msg.providerInstanceId = "inst-1"
        await store.appendMessage(msg)
        await store.appendMessage(F.text(s.id, .user, "follow up", at: 1_700_000_001, id: "m2"))

        let loaded = await store.loadMessages(sessionId: s.id)
        XCTAssertEqual(loaded.map(\.id), ["m1", "m2"])
        let first = try XCTUnwrap(loaded.first)
        XCTAssertEqual(first.sessionId, s.id)
        XCTAssertEqual(first.role, .assistant)
        XCTAssertEqual(first.parts, msg.parts)
        XCTAssertEqual(first.createdAt.timeIntervalSince1970, 1_700_000_000.25, accuracy: 0.0001)
        XCTAssertEqual(first.tokenUsage, msg.tokenUsage)
        XCTAssertEqual(first.reasoningContent, "thinking")
        XCTAssertEqual(first.streamInterruptCount, 2)
        XCTAssertEqual(first.errorInfo, "network")
        XCTAssertEqual(first.modelId, "served-model")
        XCTAssertEqual(first.modelDisplayName, "Served Model")
        XCTAssertEqual(first.providerType, "openAI")
        XCTAssertEqual(first.providerInstanceId, "inst-1")
        XCTAssertEqual(loaded.map(\.sortOrder), [0, 1])
        XCTAssertNil(loaded[1].tokenUsage)
        XCTAssertNil(loaded[1].errorInfo)
        XCTAssertNil(loaded[1].modelId)

        // Device-local columns written alongside.
        XCTAssertEqual(fx.scalar("SELECT part_flags FROM messages WHERE id = 'm1'"), "3")
        XCTAssertEqual(fx.scalar("SELECT part_flags FROM messages WHERE id = 'm2'"), "1")
        XCTAssertEqual(fx.scalar("SELECT updated_at FROM messages WHERE id = 'm2'"), "1700000001.0")

        let stats = await store.sessionWriteStats(sessionId: s.id)
        XCTAssertEqual(stats.count, 2)
        XCTAssertEqual(stats.maxSortOrder, 1)
        let empty = await store.sessionWriteStats(sessionId: "none")
        XCTAssertEqual(empty.count, 0)
        XCTAssertEqual(empty.maxSortOrder, -1)
    }

    func testAppendDropsContentlessAssistantRowsAndContinuesSortOrder() async throws {
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        await store.appendMessages([
            F.text(s.id, .user, "q", at: 1, id: "u1"),
            F.message(s.id, .assistant, [], at: 2, id: "empty"),
            F.text(s.id, .assistant, "", at: 3, id: "blank"),
            F.text(s.id, .user, "", at: 4, id: "blank-user"),
            F.message(s.id, .assistant, [F.toolResult("r")], at: 5, id: "result"),
        ])
        var loaded = await store.loadMessages(sessionId: s.id)
        XCTAssertEqual(loaded.map(\.id), ["u1", "blank-user", "result"], "only empty assistant rows are dropped")
        XCTAssertEqual(loaded.map(\.sortOrder), [0, 1, 2])

        // Sort order continues from MAX(sort_order) + 1, even across gaps.
        fx.exec("UPDATE messages SET sort_order = 10 WHERE id = 'result'")
        await store.appendMessage(F.text(s.id, .user, "next", at: 6, id: "next"))
        loaded = await store.loadMessages(sessionId: s.id)
        XCTAssertEqual(loaded.last?.id, "next")
        XCTAssertEqual(loaded.last?.sortOrder, 11)
    }

    func testLoadOrdersBySortOrderThenCreatedAtThenId() async throws {
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        await store.appendMessages([
            F.text(s.id, .user, "a", at: 5, id: "a"),
            F.text(s.id, .user, "b", at: 4, id: "b"),
            F.text(s.id, .user, "c", at: 4, id: "c"),
        ])
        fx.exec("UPDATE messages SET sort_order = 0")
        let ids = await store.loadMessages(sessionId: s.id).map(\.id)
        XCTAssertEqual(ids, ["b", "c", "a"])
    }

    // MARK: Edits

    func testUpdateMessagePartsRewritesPartsAndFlags() async throws {
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        await store.appendMessage(F.message(s.id, .assistant, [.text("x"), F.toolUse("shell_execute", "{}")], at: 1, id: "m"))
        fx.exec("UPDATE messages SET updated_at = 1 WHERE id = 'm'")
        await store.updateMessageParts(messageId: "m", parts: [.text("trimmed")])
        let loaded = await store.loadMessages(sessionId: s.id)
        XCTAssertEqual(loaded.first?.parts, [.text("trimmed")])
        XCTAssertEqual(fx.scalar("SELECT part_flags FROM messages WHERE id = 'm'"), "1")
        XCTAssertGreaterThan(Double(fx.scalar("SELECT updated_at FROM messages WHERE id = 'm'") ?? "0") ?? 0, 1)
    }

    func testUpdateMessageErrorInfoNormalisesBlankToNull() async throws {
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        await store.appendMessage(F.text(s.id, .assistant, "x", at: 1, id: "m"))

        var ok = await store.updateMessageErrorInfo(messageId: "m", errorInfo: "  timeout \n")
        XCTAssertTrue(ok)
        var loaded = await store.loadMessages(sessionId: s.id)
        XCTAssertEqual(loaded.first?.errorInfo, "timeout")

        ok = await store.updateMessageErrorInfo(messageId: "m", errorInfo: "   ")
        XCTAssertTrue(ok)
        XCTAssertNil(fx.scalar("SELECT error_info FROM messages WHERE id = 'm'"))

        ok = await store.updateMessageErrorInfo(messageId: "m", errorInfo: "again")
        ok = await store.updateMessageErrorInfo(messageId: "m", errorInfo: nil)
        XCTAssertTrue(ok)
        loaded = await store.loadMessages(sessionId: s.id)
        XCTAssertNil(loaded.first?.errorInfo)

        ok = await store.updateMessageErrorInfo(messageId: "missing", errorInfo: "x")
        XCTAssertFalse(ok)
    }

    // MARK: Truncation and deletion

    private func appendNumbered(_ store: ChatStore, _ sid: String, count: Int) async {
        await store.appendMessages((0..<count).map { i in
            F.text(sid, i % 2 == 0 ? .user : .assistant, "msg \(i)", at: Double(100 + i), id: "m\(i)")
        })
    }

    func testDeleteMessagesAfterKeepsFirstRowsByPosition() async throws {
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        await appendNumbered(store, s.id, count: 5)
        // A shifted, non-dense range (as after a prune).
        fx.exec("UPDATE messages SET sort_order = sort_order * 10 + 500 WHERE session_id = '\(s.id)'")

        await store.deleteMessagesAfter(sessionId: s.id, keepCount: 2)
        var ids = await store.loadMessages(sessionId: s.id).map(\.id)
        XCTAssertEqual(ids, ["m0", "m1"])

        await store.deleteMessagesAfter(sessionId: s.id, keepCount: 5)
        ids = await store.loadMessages(sessionId: s.id).map(\.id)
        XCTAssertEqual(ids, ["m0", "m1"], "keepCount ≥ row count deletes nothing")

        await store.deleteMessagesAfter(sessionId: s.id, keepCount: 0)
        ids = await store.loadMessages(sessionId: s.id).map(\.id)
        XCTAssertEqual(ids, [])
    }

    func testDeleteMessagesAfterIsConservativeOnDuplicateSortOrders() async throws {
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        await appendNumbered(store, s.id, count: 4)
        fx.exec("UPDATE messages SET sort_order = 1 WHERE id IN ('m1', 'm2')")
        await store.deleteMessagesAfter(sessionId: s.id, keepCount: 2)
        let ids = await store.loadMessages(sessionId: s.id).map(\.id)
        XCTAssertEqual(ids, ["m0", "m1", "m2"], "rows sharing the boundary sort_order are kept")
    }

    func testDeleteMessagesClearsOnlyThatSession() async throws {
        let store = fx.store
        let a = await store.createSession(modelId: "m")
        let b = await store.createSession(modelId: "m")
        await appendNumbered(store, a.id, count: 3)
        await store.appendMessage(F.text(b.id, .user, "keep", at: 1, id: "b0"))
        await store.deleteMessages(sessionId: a.id)
        let countA = await store.messageCount(sessionId: a.id)
        let countB = await store.messageCount(sessionId: b.id)
        let sessionStillThere = await store.sessionExists(id: a.id)
        XCTAssertEqual(countA, 0)
        XCTAssertEqual(countB, 1)
        XCTAssertTrue(sessionStillThere)
    }

    func testMessageWritesQueueSyncRecords() async throws {
        try XCTSkipUnless(UploadPolicy.allowsRecordType("Session") && UploadPolicy.allowsRecordType("Message"))
        await fx.enableDirtyTracking()
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        XCTAssertEqual(fx.dirtyRows(), [], "an empty new session is not synced")
        await appendNumbered(store, s.id, count: 3)
        XCTAssertEqual(fx.dirtyRows(), [
            "MessageV2|m0|upsert", "MessageV2|m1|upsert", "MessageV2|m2|upsert", "SessionV2|\(s.id)|upsert",
        ])

        fx.exec("DELETE FROM sync_dirty_records")
        await store.updateMessageParts(messageId: "m0", parts: [.text("e")])
        _ = await store.updateMessageErrorInfo(messageId: "m1", errorInfo: "err")
        XCTAssertEqual(fx.dirtyRows(), ["MessageV2|m0|upsert"], "error_info is device-local")

        fx.exec("DELETE FROM sync_dirty_records")
        await store.deleteMessagesAfter(sessionId: s.id, keepCount: 1)
        XCTAssertEqual(fx.dirtyRows(), ["MessageV2|m1|delete", "MessageV2|m2|delete"])

        fx.exec("DELETE FROM sync_dirty_records")
        await store.deleteMessages(sessionId: s.id)
        XCTAssertEqual(fx.dirtyRows(), ["MessageV2|m0|delete"])
    }

    func testPruneKeepsNewest2048Rows() async throws {
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        await store.appendMessages((0..<2050).map { i in
            F.text(s.id, .user, "\(i)", at: Double(i), id: String(format: "p%05d", i))
        })
        let count = await store.messageCount(sessionId: s.id)
        XCTAssertEqual(count, 2048)
        let ids = await store.loadMessages(sessionId: s.id).map(\.id)
        XCTAssertEqual(ids.first, "p00002")
        XCTAssertEqual(ids.last, "p02049")

        // pruneOldMessages on its own is a no-op at or below the threshold.
        await store.pruneOldMessages(sessionId: s.id)
        let after = await store.messageCount(sessionId: s.id)
        XCTAssertEqual(after, 2048)
    }

    // MARK: Interrupted tails

    func testInterruptedSessionsWithTailDate() async throws {
        let store = fx.store
        let finished = await store.createSession(modelId: "m")
        let pendingTool = await store.createSession(modelId: "m")
        let unanswered = await store.createSession(modelId: "m")
        let stopped = await store.createSession(modelId: "m")
        let zeroDate = await store.createSession(modelId: "m")

        await store.appendMessages([F.text(finished.id, .user, "q", at: 10), F.text(finished.id, .assistant, "a", at: 11)])
        await store.appendMessages([F.text(pendingTool.id, .user, "q", at: 20),
                                    F.message(pendingTool.id, .assistant, [F.toolUse("shell_execute", "{}")], at: 21)])
        await store.appendMessages([F.message(unanswered.id, .user, [F.toolResult("out")], at: 30)])
        await store.appendMessages([F.text(stopped.id, .user, "The user stopped the previous response. Continue.", at: 40)])
        await store.appendMessages([F.message(zeroDate.id, .user, [F.toolResult("out")], at: 0)])

        let before = Date()
        let result = await store.interruptedSessionsWithTailDate()
        XCTAssertNil(result[finished.id])
        XCTAssertEqual(result[pendingTool.id], Date(timeIntervalSince1970: 21))
        XCTAssertEqual(result[unanswered.id], Date(timeIntervalSince1970: 30))
        XCTAssertEqual(result[stopped.id], Date(timeIntervalSince1970: 40))
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(result[zeroDate.id]), before, "a zero created_at falls back to now")
        XCTAssertEqual(result.count, 4)
    }

    // MARK: Usage statistics

    func testUsageStatsPreferSnapshotAndKeepOrphans() async throws {
        let store = fx.store
        let s = await store.createSession(modelId: "session-model")
        let usage = StoredTokenUsage(inputTokens: 1, outputTokens: 2, cacheCreationTokens: 0, cacheReadTokens: 0)
        var snap = F.text(s.id, .assistant, "a", at: 1000, id: "snap")
        snap.tokenUsage = usage
        snap.modelId = "served"
        snap.modelDisplayName = "Served"
        snap.providerType = "anthropic"
        var legacy = F.text(s.id, .assistant, "b", at: 2000, id: "legacy")
        legacy.tokenUsage = usage
        let noUsage = F.text(s.id, .assistant, "c", at: 3000, id: "nousage")
        await store.appendMessages([snap, legacy, noUsage])

        // An orphan: its session row is gone but the billed tokens remain.
        let orphanSession = await store.createSession(modelId: "orphan-model")
        var orphan = F.text(orphanSession.id, .assistant, "o", at: 4000, id: "orphan")
        orphan.tokenUsage = usage
        await store.appendMessage(orphan)
        fx.exec("DELETE FROM sessions WHERE id = '\(orphanSession.id)'")
        // A row with undecodable usage is skipped.
        fx.exec("UPDATE messages SET token_usage = 'not json' WHERE id = 'nousage'")

        let records = await store.fetchUsageStats().sorted { $0.date < $1.date }
        XCTAssertEqual(records.count, 3)
        XCTAssertEqual(records[0].modelId, "served")
        XCTAssertEqual(records[0].modelDisplayName, "Served")
        XCTAssertEqual(records[0].providerType, "anthropic")
        XCTAssertTrue(records[0].hasSnapshot)
        XCTAssertEqual(records[0].usage, usage)
        XCTAssertEqual(records[0].sessionId, s.id)
        XCTAssertEqual(records[1].modelId, "session-model", "no snapshot → session model")
        XCTAssertFalse(records[1].hasSnapshot)
        XCTAssertNil(records[1].modelDisplayName)
        XCTAssertEqual(records[2].modelId, "", "orphan: no session model to fall back on")
        XCTAssertEqual(records[2].sessionId, orphanSession.id)

        // Most-used is pure SQL: INNER JOIN (orphans don't count) and any
        // non-NULL token_usage counts, decodable or not, so session-model has
        // 2 rows here (legacy + "not json"). Ties are unordered, so put served
        // clearly ahead.
        for (i, at) in [5000.0, 6000.0].enumerated() {
            var extra = F.text(s.id, .assistant, "d", at: at, id: "extra\(i)")
            extra.tokenUsage = usage
            extra.modelId = "served"
            await store.appendMessage(extra)
        }
        var most = await store.fetchMostUsedModelId(since: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(most, "served")
        most = await store.fetchMostUsedModelId(since: Date(timeIntervalSince1970: 4500))
        XCTAssertEqual(most, "served")
        most = await store.fetchMostUsedModelId(since: Date(timeIntervalSince1970: 9000))
        XCTAssertNil(most)
    }
}
