import XCTest
import CoreSpotlight
@testable import Senko

@MainActor
final class SenkoSpotlightTests: XCTestCase {
    private func chat(_ id: String, preview: String = "A game with a bird and pipes") -> ChatSession {
        ChatSession(id: id, title: "Flappy Bird", modelId: "test", createdAt: Date(), updatedAt: Date(), lastMessage: preview)
    }

    func testLockedContentIsExcludedEvenIfTemporarilyUnlocked() {
        let documents = SenkoSpotlightIndex.project(sessions: [chat("public"), chat("private")], artifacts: [], locked: ["private"], appLockEnabled: false)
        XCTAssertEqual(documents.map(\.id), ["public"])
        XCTAssertTrue(SenkoSpotlightIndex.project(sessions: [chat("public")], artifacts: [SenkoArtifact(id: "https://example.com", title: "Game")], locked: [], appLockEnabled: true).isEmpty)
    }

    func testMissingFilesAndArtifactsFromLockedChatsAreExcluded() {
        let documents = SenkoSpotlightIndex.project(sessions: [], artifacts: [
            SenkoArtifact(id: "file:///missing-\(UUID().uuidString).html", title: "Missing"),
            SenkoArtifact(id: "https://example.com/private/game", title: "Private game"),
            SenkoArtifact(id: "https://example.com/chess", title: "Chess")
        ], locked: ["private"], appLockEnabled: false)
        XCTAssertEqual(documents.map(\.title), ["Chess"])
        XCTAssertFalse(documents[0].identifier.contains("https"))
    }

    func testSemanticMetadataIsBoundedAndRenamesPreserveIdentity() {
        let document = SenkoSpotlightIndex.project(sessions: [chat("test", preview: String(repeating: "bird ", count: 2_000))], artifacts: [], locked: [], appLockEnabled: false)[0]
        XCTAssertEqual(document.summary.count, 4_000)
        let item = document.searchableItem()
        XCTAssertTrue(item.attributeSet.textContent?.contains("Flappy Bird") == true)
        XCTAssertEqual(item.attributeSet.contentDescription, document.summary)
        let renamed = SenkoSearchDocument(kind: .chat, id: document.id, title: "Bird game", summary: document.summary)
        XCTAssertEqual(document.identifier, renamed.identifier)
        XCTAssertNotEqual(document.fingerprint, renamed.fingerprint)
    }

    func testSearchIdentifiersCannotRouteArbitraryLinks() {
        XCTAssertNil(SenkoSearchDocument.destination("https://example.com"))
        XCTAssertNil(SenkoSearchDocument.destination("senko.chat."))
        XCTAssertNil(SenkoSearchDocument.destination("senko.unknown.123"))
        XCTAssertEqual(SenkoSearchDocument.destination("senko.chat.a.b")?.1, "a.b")
        XCTAssertEqual(SenkoSearchDocument.destination("senko.artifact.abc")?.0, .artifact)
    }

    func testStaleResultsDoNotOpenMissingContent() async {
        let beforeChat = DeepLinkCoordinator.shared.pendingSessionId
        let beforeArtifact = DeepLinkCoordinator.shared.pendingArtifact?.id
        await SenkoSpotlightIndex.shared.open("senko.chat.\(UUID().uuidString)")
        await SenkoSpotlightIndex.shared.open("senko.artifact.\(UUID().uuidString)")
        XCTAssertEqual(DeepLinkCoordinator.shared.pendingSessionId, beforeChat)
        XCTAssertEqual(DeepLinkCoordinator.shared.pendingArtifact?.id, beforeArtifact)
    }

    func testChatItemsCarryModelForEntityAssociation() {
        let document = SenkoSpotlightIndex.project(sessions: [chat("abc")], artifacts: [], locked: [], appLockEnabled: false)[0]
        XCTAssertEqual(document.modelId, "test")
        // Model is display-only; it must not churn the index fingerprint.
        XCTAssertEqual(document.fingerprint, SenkoSearchDocument(kind: .chat, id: "abc", title: document.title, summary: document.summary).fingerprint)
    }

    func testTranscriptSkipsInternalTurnsAndKeepsNewestText() {
        func message(_ role: MessageRole, _ parts: [ContentPart]) -> RawMessage {
            RawMessage(id: UUID().uuidString, sessionId: "s", role: role, parts: parts, createdAt: Date())
        }
        let messages = [
            message(.user, [.text("Make a game")]),
            message(.user, [.toolResult(ToolResult(toolUseId: "t", output: "secret tool output", success: true, mediaRef: nil, snapshot: nil, pageURL: nil, status: nil))]),
            message(.assistant, [.text(RawMessage.internalBridgeText)]),
            message(.assistant, [.text("Here is Flappy Bird")])
        ]
        let transcript = SessionEntity.transcript(of: messages, title: "Bird game")
        XCTAssertEqual(transcript, "Bird game\n\nUser: Make a game\n\nSenko: Here is Flappy Bird")
        let bounded = SessionEntity.transcript(of: messages, title: "Bird game", limit: 10)
        XCTAssertTrue(bounded.hasSuffix("appy Bird"))
        XCTAssertFalse(bounded.contains("Make a game"))
    }

    func testLockedChatIsNotExported() async throws {
        let id = UUID().uuidString
        SessionLockStore.shared.lock(id)
        defer { SessionLockStore.shared.unlockPermanently(id) }
        do {
            _ = try await SessionEntity(id: id, displayName: "Private", modelId: "").exportedTranscript()
            XCTFail("Locked chats must not be exported")
        } catch {}
    }
}

