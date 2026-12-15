import XCTest
@testable import Senko

@MainActor
final class VisibleChatsTests: XCTestCase {
    private let fx = SharedSessionFixture()
    private var savedActive: String?
    private var savedVisible: [String] = []
    private var registry = SenkoWindowRegistry()

    override func setUp() async throws {
        savedActive = AIChatViewModel.activeSessionId
        savedVisible = AIChatViewModel.visibleSessionIds
        AIChatViewModel.activeSessionId = nil
        AIChatViewModel.visibleSessionIds = []
        registry = SenkoWindowRegistry()
    }

    override func tearDown() async throws {
        AIChatViewModel.activeSessionId = savedActive
        AIChatViewModel.visibleSessionIds = savedVisible
        await fx.cleanUp()
    }

    private func window() -> SenkoWindowContext {
        let context = SenkoWindowContext()
        context.registry = registry
        registry.register(context)
        return context
    }

    func testBothWindowsChatsAreOnScreen() {
        let first = window(), second = window()
        first.showChat("a")
        second.showChat("b")
        XCTAssertEqual(AIChatViewModel.visibleSessionIds, ["a", "b"])
        XCTAssertTrue(AIChatViewModel.isOnScreen("a"))
        XCTAssertTrue(AIChatViewModel.isOnScreen("b"))
        XCTAssertFalse(AIChatViewModel.isOnScreen("c"))
        first.showChat(nil)
        XCTAssertFalse(AIChatViewModel.isOnScreen("a"))
    }

    func testChatLeavesWhenWindowCloses() {
        let first = window(), second = window()
        first.showChat("a")
        second.showChat("b")
        registry.unregister(second)
        XCTAssertFalse(AIChatViewModel.isOnScreen("b"))
        XCTAssertTrue(AIChatViewModel.isOnScreen("a"))
    }

    func testActiveSessionStillCountsAsOnScreen() {
        AIChatViewModel.activeSessionId = "solo"
        XCTAssertTrue(AIChatViewModel.isOnScreen("solo"))
    }

    func testOnScreenChatIsNotEvicted() {
        let ids = (0..<8).map { _ in "visible-evict-\(UUID().uuidString)" }
        defer { ids.forEach { ViewModelCache.shared.remove(sessionId: $0) } }
        window().showChat(ids[0])
        for id in ids { _ = ViewModelCache.shared.getOrCreate(for: id) }
        XCTAssertNotNil(ViewModelCache.shared.get(for: ids[0]), "the oldest entry is on screen in another window")
        XCTAssertNil(ViewModelCache.shared.get(for: ids[1]), "an off-screen one went instead")
    }

    func testOnScreenChatGetsNoUnreadBadge() async {
        let sid = await fx.makeSession()
        let vm = AIChatViewModel()
        vm.sessionId = sid
        AIChatViewModel.activeSessionId = "someone-else"
        window().showChat(sid)
        vm.agentHistory = [AgentMessage(role: .assistant, parts: [.text("a")])]
        SessionBadgeStore.shared.remove(.unread, for: sid)
        vm.endBackgroundProcessing()
        XCTAssertFalse(SessionBadgeStore.shared.badgeStates[sid]?.contains(.unread) ?? false)
        XCTAssertEqual(vm.lastBadgedAssistantTurnCount, 1, "its count still advances")
    }

    // MARK: A draft's first message creates the stored chat

    private func created(_ real: String, from draft: String) -> Notification {
        Notification(name: .sessionDidCreate, object: real, userInfo: ["draftId": draft])
    }

    func testDraftOnScreenBecomesItsStoredChat() {
        let navigation = RootNavigationState()
        let context = window()
        let draft = DraftSessionID.make()
        context.showChat(draft)
        XCTAssertEqual(navigation.draftStored(created("real", from: draft), visible: draft, in: context), "real")
        XCTAssertEqual(context.sessionIds, ["real"])
        XCTAssertTrue(AIChatViewModel.isOnScreen("real"))
        XCTAssertEqual(navigation.activeDraftId, draft)
        XCTAssertEqual(navigation.newSessionRealId, "real")
    }

    func testAnotherWindowsDraftChangesNothing() {
        let navigation = RootNavigationState()
        let context = window()
        context.showChat("mine")
        XCTAssertNil(navigation.draftStored(created("real", from: DraftSessionID.make()), visible: "mine", in: context))
        XCTAssertEqual(context.sessionIds, ["mine"])
        XCTAssertNil(navigation.newSessionRealId)
    }

    func testReplyInADraftOnScreenGetsNoUnreadBadge() async {
        let sid = await fx.makeSession()
        let navigation = RootNavigationState()
        let context = window()
        let draft = DraftSessionID.make()
        context.showChat(draft)
        navigation.draftStored(created(sid, from: draft), visible: draft, in: context)
        let vm = AIChatViewModel()
        vm.sessionId = sid
        AIChatViewModel.activeSessionId = "someone-else"
        vm.agentHistory = [AgentMessage(role: .assistant, parts: [.text("a")])]
        SessionBadgeStore.shared.remove(.unread, for: sid)
        vm.endBackgroundProcessing()
        XCTAssertFalse(SessionBadgeStore.shared.badgeStates[sid]?.contains(.unread) ?? false)
    }

    func testShowingTheDraftAgainKeepsItsStoredChat() {
        let draft = DraftSessionID.make()
        XCTAssertEqual(SessionSwitch.stored(draft, draftRealId: "real", draftId: draft), "real")
        XCTAssertEqual(SessionSwitch.stored(draft, draftRealId: nil, draftId: nil), draft, "no stored chat yet")
        XCTAssertEqual(SessionSwitch.stored("other", draftRealId: "real", draftId: draft), "other")
        XCTAssertNil(SessionSwitch.stored(nil, draftRealId: "real", draftId: draft))
    }

    private func plant(_ name: String, in session: String) throws -> URL {
        let file = AIChatViewModel.senkoPersistentBase
            .appendingPathComponent(session, isDirectory: true)
            .appendingPathComponent("outputs", isDirectory: true)
            .appendingPathComponent(name)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: file)
        addTeardownBlock { try? FileManager.default.removeItem(at: AIChatViewModel.senkoPersistentBase.appendingPathComponent(session, isDirectory: true)) }
        return file
    }

    func testNativeResolverStaysInsideItsChat() throws {
        let a = "vis-a-\(UUID().uuidString)", b = "vis-b-\(UUID().uuidString)"
        let name = "only-in-a-\(UUID().uuidString).jpg"
        _ = try plant(name, in: a)
        AIChatViewModel.activeSessionId = a
        window().showChat(a)
        let url = try XCTUnwrap(URL(string: "senko://outputs/\(name)"))
        XCTAssertNil(resolveSenkoFileURLForNativeText(url: url, sessionId: b))
    }

    func testNativeResolverFindsItsOwnChatWhileAnotherIsActive() throws {
        let a = "vis-a-\(UUID().uuidString)", b = "vis-b-\(UUID().uuidString)"
        let name = "only-in-a-\(UUID().uuidString).jpg"
        let file = try plant(name, in: a)
        AIChatViewModel.activeSessionId = b
        let url = try XCTUnwrap(URL(string: "senko://outputs/\(name)"))
        XCTAssertEqual(resolveSenkoFileURLForNativeText(url: url, sessionId: a)?.path, file.path)
    }

    func testNoSessionUsesOnlyTheActiveChat() throws {
        let a = "vis-a-\(UUID().uuidString)", b = "vis-b-\(UUID().uuidString)"
        let elsewhere = "only-in-b-\(UUID().uuidString).txt", here = "only-in-a-\(UUID().uuidString).txt"
        _ = try plant(elsewhere, in: b)
        let file = try plant(here, in: a)
        AIChatViewModel.activeSessionId = a
        window().showChat(b)
        let missing = try XCTUnwrap(URL(string: "senko://outputs/\(elsewhere)"))
        XCTAssertNil(resolveSenkoFileURL(url: missing))
        XCTAssertNil(resolveSenkoFileURLCached(url: missing))
        XCTAssertNil(resolveSenkoFileURLForNativeText(url: missing, sessionId: nil))
        let found = try XCTUnwrap(URL(string: "senko://outputs/\(here)"))
        XCTAssertEqual(resolveSenkoFileURLForNativeText(url: found, sessionId: nil)?.path, file.path)
    }

    func testSameNameInTwoChatsStaysTwoFiles() throws {
        let a = "vis-a-\(UUID().uuidString)", b = "vis-b-\(UUID().uuidString)"
        let name = "same-\(UUID().uuidString).jpg", onlyInA = "only-in-a-\(UUID().uuidString).jpg"
        let inA = try plant(name, in: a), inB = try plant(name, in: b)
        _ = try plant(onlyInA, in: a)
        // Same size and mtime, so only the chat can tell the two cache keys apart.
        let stamp = Date(timeIntervalSince1970: 1_000_000)
        for file in [inA, inB] { try FileManager.default.setAttributes([.modificationDate: stamp], ofItemAtPath: file.path) }
        AIChatViewModel.activeSessionId = a
        let source = "senko://outputs/\(name)"
        let url = try XCTUnwrap(URL(string: source))
        XCTAssertEqual(resolveSenkoFileURLForNativeText(url: url, sessionId: a)?.path, inA.path)
        XCTAssertEqual(resolveSenkoFileURLForNativeText(url: url, sessionId: b)?.path, inB.path)
        XCTAssertEqual(resolveSenkoFileURLCached(url: url, sessionID: a)?.path, inA.path)
        XCTAssertEqual(resolveSenkoFileURLCached(url: url, sessionID: b)?.path, inB.path)
        XCTAssertNotEqual(senkoMediaCacheKey(for: source, sessionID: a), senkoMediaCacheKey(for: source, sessionID: b))
        let missingInB = "senko://outputs/\(onlyInA)"
        XCTAssertNotEqual(senkoMediaCacheKey(for: missingInB, sessionID: a), senkoMediaCacheKey(for: missingInB, sessionID: b))
        XCTAssertEqual(senkoMediaCacheKey(for: "https://x.y/a.png", sessionID: a), "https://x.y/a.png", "the web is not per chat")
    }

    private func media(in rendered: NSAttributedString) -> [any ChatScopedAttachment] {
        var found: [any ChatScopedAttachment] = []
        rendered.enumerateAttribute(.attachment, in: NSRange(location: 0, length: rendered.length)) { value, _, _ in
            if let attachment = value as? any ChatScopedAttachment { found.append(attachment) }
        }
        return found
    }

    private let mediaMarkdown = "![i](senko://outputs/x.jpg)\n\n![v](senko://outputs/x.mp4)\n\n![a](senko://outputs/x.mp3)\n"

    func testRendererTellsMediaWhichChatItIn() {
        let session = MarkdownRenderSession()
        let inA = media(in: session.render(blocks: [BlockNode](markdown: mediaMarkdown), messageId: nil, sessionId: "chat-a"))
        XCTAssertEqual(inA.map(\.sessionId), ["chat-a", "chat-a", "chat-a"])
        let inB = media(in: session.render(blocks: [BlockNode](markdown: mediaMarkdown), messageId: nil, sessionId: "chat-b"))
        XCTAssertEqual(inB.map(\.sessionId), ["chat-b", "chat-b", "chat-b"], "one renderer can outlive a chat")
        XCTAssertEqual(inA.map(\.sessionId), ["chat-a", "chat-a", "chat-a"], "chat A's attachments are not reused for B")
    }

    func testStampingGivesPrerenderedMediaItsChat() {
        let rendered = renderMarkdownBlocks([BlockNode](markdown: mediaMarkdown))
        XCTAssertEqual(media(in: rendered).map(\.sessionId), [nil, nil, nil])
        rendered.stampCardContext(messageId: nil, sessionId: "chat-a")
        XCTAssertEqual(media(in: rendered).map(\.sessionId), ["chat-a", "chat-a", "chat-a"])
        rendered.stampCardContext(messageId: nil, sessionId: nil)
        XCTAssertEqual(media(in: rendered).map(\.sessionId), ["chat-a", "chat-a", "chat-a"], "a view without a chat keeps what's known")
    }

    func testPrerenderedMessageKnowsItsChat() throws {
        let vm = AIChatViewModel()
        vm.sessionId = "chat-a"
        let block = AssistantBlock(kind: .text, content: mediaMarkdown)
        vm.cacheAttributedString(for: block)
        XCTAssertEqual(media(in: try XCTUnwrap(block.cachedAttributedString)).map(\.sessionId), ["chat-a", "chat-a", "chat-a"])
    }

    func testSessionScopedResolverIgnoresOtherChats() throws {
        let a = "vis-a-\(UUID().uuidString)", b = "vis-b-\(UUID().uuidString)"
        let name = "only-in-b-\(UUID().uuidString).txt"
        _ = try plant(name, in: b)
        AIChatViewModel.activeSessionId = a
        window().showChat(b)
        let url = try XCTUnwrap(URL(string: "senko://outputs/\(name)"))
        XCTAssertNil(resolveSenkoFileURL(url: url, sessionID: a))
        XCTAssertNil(resolveSenkoFileURLCached(url: url, sessionID: a))
    }
}
