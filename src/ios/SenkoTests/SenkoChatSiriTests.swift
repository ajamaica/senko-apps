import AppIntents
import XCTest
@testable import Senko

final class SenkoChatSiriTests: XCTestCase {
    func testPromptJoinsSubjectContentAndLinks() {
        let text = SenkoChatSiriPrompt.text(subject: AttributedString(" Trip "), content: AttributedString("Plan three days\n"),
                                            links: [URL(string: "https://example.com/a")!], locations: [])
        XCTAssertEqual(text, "Trip\n\nPlan three days\n\nhttps://example.com/a")
    }

    func testPromptIsEmptyWhenNothingWasSaid() {
        XCTAssertEqual(SenkoChatSiriPrompt.text(subject: nil, content: AttributedString("  \n"), links: [], locations: []), "")
    }

    func testMessageIdentifierRoundTrips() {
        let id = SenkoMessageEntity.identifier(session: "s-1", message: "m#2")
        let parts = SenkoMessageEntity.split(id)
        XCTAssertEqual(parts?.session, "s-1")
        XCTAssertEqual(parts?.message, "m#2")
        XCTAssertNil(SenkoMessageEntity.split("no-separator"))
        XCTAssertNil(SenkoMessageEntity.split("#m"))
        XCTAssertNil(SenkoMessageEntity.split("s#"))
    }

    func testMessageTextSkipsTurnsWithNothingToRead() {
        let said = RawMessage(id: "m1", sessionId: "s", role: .user, parts: [.text("  hello  ")], createdAt: Date())
        XCTAssertEqual(SenkoMessageEntity.text(of: said), "hello")
        let blank = RawMessage(id: "m2", sessionId: "s", role: .assistant, parts: [.text("  ")], createdAt: Date())
        XCTAssertNil(SenkoMessageEntity.text(of: blank))
    }

    func testPeopleAreSenkoAndMe() async throws {
        let found = try await SenkoMessagePerson.SenkoMessagePersonQuery().entities(for: ["senko", "someone", "me"])
        XCTAssertEqual(found.map(\.id), ["senko", "me"])
        XCTAssertTrue(found[1].person.isMe)
        XCTAssertFalse(found[0].person.isMe)
    }
}
