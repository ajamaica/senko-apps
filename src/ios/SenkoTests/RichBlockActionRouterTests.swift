import XCTest
@testable import Senko

@MainActor
private final class FakeHandler: RichBlockActionHandling {
    var history: Set<UUID> = []
    var richBlockSessionId: String?
    private(set) var performed = 0
    init(session: String? = nil) { richBlockSessionId = session }
    func performRichBlockAction(_ request: RichBlockActionRequest) async -> RichBlockActionResult {
        performed += 1
        return .sent
    }
    func isHistoryMessage(_ id: UUID) -> Bool { history.contains(id) }
}

@MainActor
final class RichBlockActionRouterTests: XCTestCase {
    func testIsHistoryMessageAsksTheHandler() {
        let handler = FakeHandler()
        let old = UUID(), new = UUID()
        handler.history = [old]
        RichBlockActionRouter.register(handler)
        defer { RichBlockActionRouter.unregister(handler) }
        XCTAssertTrue(RichBlockActionRouter.isHistoryMessage(old))
        XCTAssertFalse(RichBlockActionRouter.isHistoryMessage(new))
        XCTAssertFalse(RichBlockActionRouter.isHistoryMessage(nil))
    }

    func testNoHandlerMeansNotHistory() {
        let handler = FakeHandler()
        let id = UUID()
        handler.history = [id]
        RichBlockActionRouter.register(handler)
        RichBlockActionRouter.unregister(handler)
        XCTAssertFalse(RichBlockActionRouter.isHistoryMessage(id))
    }

    // MARK: One handler per chat

    private func request() -> RichBlockActionRequest {
        RichBlockActionRequest(messageId: UUID(), language: "demo", action: .sendPrompt("hi"))
    }

    func testEachCardReachesItsOwnChat() async {
        let a = FakeHandler(session: "a"), b = FakeHandler(session: "b")
        RichBlockActionRouter.register(a)
        RichBlockActionRouter.register(b)
        defer { RichBlockActionRouter.unregister(a); RichBlockActionRouter.unregister(b) }
        _ = await RichBlockActionRouter.perform(request(), sessionId: "a")
        XCTAssertEqual(a.performed, 1)
        XCTAssertEqual(b.performed, 0)
        _ = await RichBlockActionRouter.perform(request(), sessionId: "b")
        XCTAssertEqual(b.performed, 1)
    }

    func testCardWithoutASessionReachesTheLatestChat() async {
        let a = FakeHandler(session: "a"), b = FakeHandler(session: "b")
        RichBlockActionRouter.register(a)
        RichBlockActionRouter.register(b)
        defer { RichBlockActionRouter.unregister(a); RichBlockActionRouter.unregister(b) }
        _ = await RichBlockActionRouter.perform(request(), sessionId: nil)
        XCTAssertEqual(a.performed, 0)
        XCTAssertEqual(b.performed, 1)
    }

    func testUnregisteringOneChatLeavesTheOtherWorking() async {
        let a = FakeHandler(session: "a"), b = FakeHandler(session: "b")
        RichBlockActionRouter.register(a)
        RichBlockActionRouter.register(b)
        RichBlockActionRouter.unregister(b)
        defer { RichBlockActionRouter.unregister(a) }
        let direct = await RichBlockActionRouter.perform(request(), sessionId: "a")
        XCTAssertEqual(direct, .sent)
        XCTAssertEqual(a.performed, 1)
        let latest = await RichBlockActionRouter.perform(request(), sessionId: nil)
        XCTAssertEqual(latest, .sent, "latest is now a")
        XCTAssertEqual(a.performed, 2)
    }

    func testCardOfAClosedChatIsRejectedNotSentElsewhere() async {
        let a = FakeHandler(session: "a")
        RichBlockActionRouter.register(a)
        defer { RichBlockActionRouter.unregister(a) }
        let result = await RichBlockActionRouter.perform(request(), sessionId: "gone")
        guard case .rejected = result else { return XCTFail("expected a rejection, got \(result)") }
        XCTAssertEqual(a.performed, 0)
    }

    func testHistoryIsAskedOfTheCardsOwnChat() {
        let a = FakeHandler(session: "a"), b = FakeHandler(session: "b")
        let message = UUID()
        a.history = [message]
        RichBlockActionRouter.register(a)
        RichBlockActionRouter.register(b)
        defer { RichBlockActionRouter.unregister(a); RichBlockActionRouter.unregister(b) }
        XCTAssertTrue(RichBlockActionRouter.isHistoryMessage(message, sessionId: "a"))
        XCTAssertFalse(RichBlockActionRouter.isHistoryMessage(message, sessionId: "b"))
        XCTAssertFalse(RichBlockActionRouter.isHistoryMessage(message, sessionId: nil), "latest is b")
    }
}
