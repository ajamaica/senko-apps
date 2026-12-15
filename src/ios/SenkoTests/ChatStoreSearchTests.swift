import XCTest
@testable import Senko

/// Characterisation tests for ChatStore's search and query surface:
/// searchSessions, querySessionsMeta, searchMessages, loadMessagePage and
/// messageCount.
///
/// LIKE patterns are built as `%<query>%` with no ESCAPE clause, so `%` and
/// `_` in a query act as wildcards, and SQLite's LIKE is case-insensitive for
/// ASCII. Quotes are safe because every pattern is a bound parameter. The
/// match runs against the raw `parts_json`, so JSON syntax itself can match.
final class ChatStoreSearchTests: XCTestCase {
    private typealias F = ChatStoreFixtures
    private var fx: ChatStoreFixture!

    override func setUp() async throws {
        fx = ChatStoreFixture()
    }

    override func tearDown() async throws {
        await fx.tearDown()
        fx = nil
    }

    private func setUpdatedAt(_ id: String, _ value: Double) {
        fx.exec("UPDATE sessions SET updated_at = \(value) WHERE id = '\(id)'")
    }

    func testToolPreviewFallbacksAndMemoryKeywordTypes() async throws {
        let session = await fx.store.createSession(modelId: "m", title: "Tools")
        let values = [
            ("url", "browser_use", #"{"url":"https://example.com/a"}"#, "browse https://example.com/a"),
            ("action", "browser_use", #"{"action":" click "}"#, "browser_use click"),
            ("blank", "shell_execute", #"{"command":" \t "}"#, "🔧 shell_execute"),
            ("mixed", "memory_get", #"{"keywords":["a",1]}"#, "memory_get: a"),
            ("spaces", "memory_get", #"{"keywords":[""," "]}"#, "memory_get: ,  "),
            ("scalar", "memory_get", #"{"keywords":" a b "}"#, "memory_get: a b"),
        ]
        for (id, name, input, _) in values {
            await fx.store.appendMessage(F.message(session.id, .assistant, [F.toolUse(name, input)], at: 1, id: id))
        }
        let hits = await fx.store.searchMessages(sessionIds: [session.id], keywords: [""])
        let snippets = Dictionary(uniqueKeysWithValues: hits.map { ($0.messageId, $0.snippet) })
        for (id, _, _, expected) in values { XCTAssertEqual(snippets[id], expected, id) }
    }

    func testReminderRemovalCollapsesBlankLinesBeforePaging() async throws {
        let session = await fx.store.createSession(modelId: "m", title: "Markers")
        let text = "Before.\n\n<system-reminder>hidden</system-reminder>\n\nAfter."
        await fx.store.appendMessage(F.text(session.id, .user, text, at: 1))
        let page = await fx.store.loadMessagePage(sessionId: session.id)
        XCTAssertEqual(page.map(\.text), ["Before.\n\nAfter."])
        let metadata = await fx.store.querySessionsMeta(sessionIds: [session.id])
        XCTAssertEqual(metadata.first?.preview, "Before. After.")
        let hits = await fx.store.searchMessages(sessionIds: [session.id], keywords: ["Before"])
        XCTAssertEqual(hits.first?.snippet, "Before. After.")
    }

    // MARK: searchSessions

    func testSearchSessionsTitleAndMessageHits() async throws {
        let store = fx.store
        let byTitle = await store.createSession(modelId: "m", title: "Kyoto trip")
        let byMessage = await store.createSession(modelId: "m", title: "Untitled")
        let neither = await store.createSession(modelId: "m", title: "Other")
        await store.appendMessages([
            F.text(byMessage.id, .user, "planning for kyoto in spring", at: 1),
            F.text(byMessage.id, .assistant, "Kyoto has temples", at: 2),
        ])
        await store.appendMessage(F.text(neither.id, .user, "nothing relevant", at: 1))
        setUpdatedAt(byTitle.id, 100)
        setUpdatedAt(byMessage.id, 200)

        let results = await store.searchSessions(query: "KYOTO")
        XCTAssertEqual(results.map(\.session.id), [byMessage.id, byTitle.id], "updated_at DESC")
        let messageHit = results[0]
        XCTAssertFalse(messageHit.titleMatched)
        XCTAssertEqual(messageHit.matchSnippet, "Kyoto has temples", "snippet is the newest matching message")
        XCTAssertEqual(messageHit.session.lastMessage, "Kyoto has temples")
        XCTAssertEqual(messageHit.session.title, "Untitled")
        let titleHit = results[1]
        XCTAssertTrue(titleHit.titleMatched)
        XCTAssertNil(titleHit.matchSnippet)

        let miss = await store.searchSessions(query: "osaka")
        XCTAssertTrue(miss.isEmpty)
        let empty = await store.searchSessions(query: "")
        XCTAssertTrue(empty.isEmpty)
    }

    func testSearchSessionsWildcardsAndQuotes() async throws {
        let store = fx.store
        let quoted = await store.createSession(modelId: "m", title: "Bob's notes")
        let underscore = await store.createSession(modelId: "m", title: "file_name")
        let other = await store.createSession(modelId: "m", title: "filexname")
        let untitledWithMessage = await store.createSession(modelId: "m")
        await store.appendMessage(F.text(untitledWithMessage.id, .user, "hello", at: 1))
        let untitledEmpty = await store.createSession(modelId: "m")

        var ids = Set(await store.searchSessions(query: "'s n").map(\.session.id))
        XCTAssertEqual(ids, [quoted.id])

        // `_` matches any single character, so it is not literal.
        ids = Set(await store.searchSessions(query: "file_name").map(\.session.id))
        XCTAssertEqual(ids, [underscore.id, other.id])

        // `%` matches everything with a title or at least one message.
        ids = Set(await store.searchSessions(query: "%").map(\.session.id))
        XCTAssertEqual(ids, [quoted.id, underscore.id, other.id, untitledWithMessage.id])
        XCTAssertFalse(ids.contains(untitledEmpty.id))

        // A double quote matches the JSON syntax of every stored message.
        ids = Set(await store.searchSessions(query: "\"").map(\.session.id))
        XCTAssertEqual(ids, [untitledWithMessage.id])
    }

    // MARK: querySessionsMeta

    func testQuerySessionsMetaFiltersAndPreview() async throws {
        let store = fx.store
        let a = await store.createSession(modelId: "m", title: "Alpha", source: "widget")
        let b = await store.createSession(modelId: "m", title: "Beta")
        let c = await store.createSession(modelId: "m")
        await store.appendMessages([
            F.text(a.id, .assistant, "assistant first", at: 1),
            F.text(a.id, .user, "first user " + String(repeating: "z", count: 80), at: 2),
            F.text(a.id, .user, "second user mentions banana", at: 3),
        ])
        await store.appendMessage(F.text(b.id, .user, "banana bread recipe", at: 1))
        setUpdatedAt(a.id, 300)
        setUpdatedAt(b.id, 200)
        setUpdatedAt(c.id, 100)

        var metas = await store.querySessionsMeta()
        XCTAssertEqual(metas.map(\.id), [a.id, b.id, c.id])
        let alpha = metas[0]
        XCTAssertEqual(alpha.title, "Alpha")
        XCTAssertEqual(alpha.source, "widget")
        XCTAssertEqual(alpha.messageCount, 3)
        XCTAssertEqual(alpha.preview, String(("first user " + String(repeating: "z", count: 80)).prefix(60)),
                       "first user message, capped at 60")
        XCTAssertEqual(alpha.lastActive.timeIntervalSince1970, 300)
        XCTAssertNil(metas[2].preview)
        XCTAssertEqual(metas[2].messageCount, 0)

        metas = await store.querySessionsMeta(limit: 2)
        XCTAssertEqual(metas.map(\.id), [a.id, b.id])

        metas = await store.querySessionsMeta(sessionIds: [c.id, a.id])
        XCTAssertEqual(metas.map(\.id), [a.id, c.id])

        metas = await store.querySessionsMeta(keywords: ["banana"])
        XCTAssertEqual(metas.map(\.id), [a.id, b.id])
        metas = await store.querySessionsMeta(keywords: ["banana", "bread"])
        XCTAssertEqual(metas.map(\.id), [b.id], "keywords are ANDed")
        metas = await store.querySessionsMeta(keywords: ["alp"])
        XCTAssertEqual(metas.map(\.id), [a.id], "title matches too")

        metas = await store.querySessionsMeta(startDate: Date(timeIntervalSince1970: 150),
                                              endDate: Date(timeIntervalSince1970: 200))
        XCTAssertEqual(metas.map(\.id), [b.id], "inclusive updated_at range")
        metas = await store.querySessionsMeta(sessionIds: [a.id, b.id], keywords: ["banana"], limit: 1,
                                              startDate: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(metas.map(\.id), [a.id])
    }

    // MARK: searchMessages

    func testSearchMessagesKeywordsScopeAndOrdering() async throws {
        let store = fx.store
        let a = await store.createSession(modelId: "m", title: "Alpha")
        let untitled = await store.createSession(modelId: "m", title: "")
        await store.appendMessages([
            F.text(a.id, .user, "the red fox", at: 10, id: "a1"),
            F.text(a.id, .assistant, "a red fox jumps over", at: 20, id: "a2"),
            F.message(a.id, .assistant, [F.toolUse("shell_execute", #"{"command":"echo red"}"#)], at: 25, id: "a3"),
        ])
        await store.appendMessage(F.text(untitled.id, .user, "RED balloon", at: 30, id: "u1"))

        var hits = await store.searchMessages(keywords: ["red"])
        XCTAssertEqual(hits.map(\.messageId), ["u1", "a3", "a2", "a1"], "created_at DESC")
        XCTAssertNil(hits[0].sessionTitle, "empty title reads as nil")
        XCTAssertEqual(hits[2].sessionTitle, "Alpha")
        XCTAssertEqual(hits[2].role, "assistant")
        XCTAssertEqual(hits[2].createdAt, Date(timeIntervalSince1970: 20))
        XCTAssertEqual(hits[1].snippet, "$ echo red", "tool rows are searched through their preview text")

        hits = await store.searchMessages(keywords: ["red", "fox"])
        XCTAssertEqual(hits.map(\.messageId), ["a2", "a1"])
        hits = await store.searchMessages(sessionIds: [untitled.id], keywords: ["red"])
        XCTAssertEqual(hits.map(\.messageId), ["u1"])
        hits = await store.searchMessages(keywords: ["red"], limit: 2)
        XCTAssertEqual(hits.map(\.messageId), ["u1", "a3"])
        hits = await store.searchMessages(keywords: ["red"], startDate: Date(timeIntervalSince1970: 15),
                                          endDate: Date(timeIntervalSince1970: 25))
        XCTAssertEqual(hits.map(\.messageId), ["a3", "a2"])
        hits = await store.searchMessages(keywords: [])
        XCTAssertTrue(hits.isEmpty)
        hits = await store.searchMessages(keywords: ["purple"])
        XCTAssertTrue(hits.isEmpty)
    }

    func testSearchMessagesSkipsRowsWithoutPreviewTextAndCentresSnippet() async throws {
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        let long = String(repeating: "a", count: 700) + " needle " + String(repeating: "b", count: 700)
        await store.appendMessages([
            F.message(s.id, .user, [F.toolResult("needle in a tool result")], at: 1, id: "result"),
            F.text(s.id, .user, long, at: 2, id: "long"),
        ])
        let hits = await store.searchMessages(keywords: ["needle"])
        // Search snippets come from the 100-char list preview, so a match past
        // the preview's end yields the preview head.
        XCTAssertEqual(hits.map(\.messageId), ["long"], "tool-result rows have no preview text")
        XCTAssertEqual(hits.first?.snippet, String(repeating: "a", count: 100))

        let quoted = await store.searchMessages(keywords: ["\"type\""])
        XCTAssertEqual(quoted.map(\.messageId), ["long"], "JSON syntax matches; empty-text rows still skipped")
    }

    func testSearchMessagesWildcards() async throws {
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        await store.appendMessages([
            F.text(s.id, .user, "100% sure", at: 1, id: "pct"),
            F.text(s.id, .user, "1000 sure", at: 2, id: "digits"),
            F.text(s.id, .user, "it's here", at: 3, id: "quote"),
        ])
        var hits = await store.searchMessages(keywords: ["100%"])
        XCTAssertEqual(Set(hits.map(\.messageId)), ["pct", "digits"], "% is a wildcard")
        hits = await store.searchMessages(keywords: ["10_0"])
        XCTAssertEqual(hits.map(\.messageId), ["digits"], "_ is a wildcard")
        hits = await store.searchMessages(keywords: ["it's"])
        XCTAssertEqual(hits.map(\.messageId), ["quote"])
    }

    // MARK: loadMessagePage / messageCount

    func testLoadMessagePagePagingAndTruncation() async throws {
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        await store.appendMessages((0..<5).map { i in
            F.text(s.id, i % 2 == 0 ? .user : .assistant, "message number \(i)", at: Double(100 + i), id: "m\(i)")
        })

        var page = await store.loadMessagePage(sessionId: s.id)
        XCTAssertEqual(page.map(\.messageId), ["m0", "m1", "m2", "m3", "m4"])
        XCTAssertEqual(page.map(\.role), ["user", "assistant", "user", "assistant", "user"])
        XCTAssertEqual(page[2].text, "message number 2")
        XCTAssertFalse(page[2].truncated)
        XCTAssertEqual(page[2].createdAt, Date(timeIntervalSince1970: 102))

        page = await store.loadMessagePage(sessionId: s.id, offset: 1, limit: 2)
        XCTAssertEqual(page.map(\.messageId), ["m1", "m2"])
        page = await store.loadMessagePage(sessionId: s.id, offset: 4, limit: 10)
        XCTAssertEqual(page.map(\.messageId), ["m4"])
        page = await store.loadMessagePage(sessionId: s.id, offset: 9)
        XCTAssertTrue(page.isEmpty)

        page = await store.loadMessagePage(sessionId: s.id, limit: 1, maxChars: 7)
        XCTAssertEqual(page.first?.text, "message")
        XCTAssertEqual(page.first?.truncated, true)
        page = await store.loadMessagePage(sessionId: s.id, limit: 1, maxChars: 16)
        XCTAssertEqual(page.first?.truncated, false, "exactly maxChars is not truncated")

        page = await store.loadMessagePage(sessionId: s.id, startDate: Date(timeIntervalSince1970: 101),
                                           endDate: Date(timeIntervalSince1970: 103))
        XCTAssertEqual(page.map(\.messageId), ["m1", "m2", "m3"])
        page = await store.loadMessagePage(sessionId: s.id, offset: 1, limit: 1,
                                           startDate: Date(timeIntervalSince1970: 101))
        XCTAssertEqual(page.map(\.messageId), ["m2"], "LIMIT/OFFSET apply after the date filter")

        var count = await store.messageCount(sessionId: s.id)
        XCTAssertEqual(count, 5)
        count = await store.messageCount(sessionId: s.id, startDate: Date(timeIntervalSince1970: 101),
                                         endDate: Date(timeIntervalSince1970: 103))
        XCTAssertEqual(count, 3)
        count = await store.messageCount(sessionId: s.id, endDate: Date(timeIntervalSince1970: 100))
        XCTAssertEqual(count, 1)
        count = await store.messageCount(sessionId: "none")
        XCTAssertEqual(count, 0)
    }

    func testLoadMessagePageUsesFullTextAndSkipsEmptyRows() async throws {
        let store = fx.store
        let s = await store.createSession(modelId: "m")
        let long = "# Heading\n" + String(repeating: "x", count: 200)
        let ref = MediaRef(id: "i", relativePath: "\(s.id)/attachments/i.png", mimeType: "image/png", originalFileName: nil)
        await store.appendMessages([
            F.message(s.id, .user, [.text("part one"), .text("**part two**")], at: 1, id: "multi"),
            F.text(s.id, .assistant, long, at: 2, id: "long"),
            F.message(s.id, .user, [.mediaRef(ref)], at: 3, id: "media"),
            F.message(s.id, .assistant, [F.toolUse("file_write", #"{"path":"/w"}"#)], at: 4, id: "tool"),
            F.message(s.id, .user, [F.toolResult("result body")], at: 5, id: "result"),
            F.text(s.id, .user, "<user-attached-files>f</user-attached-files>", at: 6, id: "only-files"),
        ])
        let page = await store.loadMessagePage(sessionId: s.id)
        let byId = Dictionary(uniqueKeysWithValues: page.map { ($0.messageId, $0.text) })
        XCTAssertEqual(page.map(\.messageId), ["multi", "long", "media", "tool", "result"])
        XCTAssertEqual(byId["multi"], "part one\n\n**part two**", "every text part, markdown intact")
        XCTAssertEqual(byId["long"], long, "no 100-char preview cap")
        XCTAssertEqual(byId["media"], "[Image]")
        XCTAssertEqual(byId["tool"], "Writing /w")
        XCTAssertEqual(byId["result"], "[Tool result: result body]")
        let count = await store.messageCount(sessionId: s.id)
        XCTAssertEqual(count, 6, "messageCount counts rows the page skips")
    }
}
