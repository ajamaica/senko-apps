import XCTest
@testable import Senko

final class ArtifactAndVoiceIntentTests: XCTestCase {
    @MainActor
    func testUnknownArtifactDoesNotOpenOrResolve() async throws {
        let unknown = UUID().uuidString
        let entities = try await ArtifactEntityQuery().entities(for: [unknown])
        XCTAssertTrue(entities.isEmpty)
        let before = DeepLinkCoordinator.shared.pendingArtifact?.id
        var intent = OpenArtifactIntent()
        intent.artifact = ArtifactEntity(id: unknown, title: "Missing")
        _ = try await intent.perform()
        XCTAssertEqual(DeepLinkCoordinator.shared.pendingArtifact?.id, before)
    }

    @MainActor
    func testVoiceUsesTheExistingOneShotWorkflow() async throws {
        let router = QuickActionRouter.shared
        router.openWidget(taskID: "chess")
        let before = router.newChatTrigger
        _ = try await StartVoiceConversationIntent().perform()
        XCTAssertEqual(router.newChatTrigger, before + 1)
        XCTAssertNil(router.consumeWidgetDraft())
        if case .ensuringHome(.startVoice) = QuickActionWorkflow.shared.state { }
        else { XCTFail("Voice intent must enter the standard voice workflow") }
        QuickActionWorkflow.shared.reset(reason: "intent test cleanup")
    }

    @MainActor
    func testStopDoesNotCreateAnUnknownSession() async throws {
        let id = UUID().uuidString
        var intent = StopTaskIntent()
        intent.session = SessionEntity(id: id, displayName: "Missing", modelId: "")
        _ = try await intent.perform()
        XCTAssertNil(ViewModelCache.shared.get(for: id))
    }

    @MainActor
    func testStopOnlyCancelsTheChosenRunningSession() async throws {
        let first = UUID().uuidString
        let second = UUID().uuidString
        let cache = ViewModelCache.shared
        let vm1 = cache.getOrCreate(for: first).vm
        let vm2 = cache.getOrCreate(for: second).vm
        defer { cache.remove(sessionId: first); cache.remove(sessionId: second) }
        vm1.isProcessing = true
        vm2.isProcessing = true
        XCTAssertTrue(cache.runningSessionIDs.contains(first))
        XCTAssertTrue(cache.runningSessionIDs.contains(second))
        var intent = StopTaskIntent()
        intent.session = SessionEntity(id: first, displayName: "First", modelId: "")
        _ = try await intent.perform()
        XCTAssertFalse(vm1.isProcessing)
        XCTAssertTrue(vm2.isProcessing)
    }

    @MainActor
    func testStopControlCancelsEveryRunningSession() async throws {
        let first = UUID().uuidString
        let second = UUID().uuidString
        let cache = ViewModelCache.shared
        let vm1 = cache.getOrCreate(for: first).vm
        let vm2 = cache.getOrCreate(for: second).vm
        defer { cache.remove(sessionId: first); cache.remove(sessionId: second) }
        vm1.isProcessing = true
        vm2.isProcessing = true
        _ = try await StopTaskControlIntent().perform()
        XCTAssertFalse(vm1.isProcessing)
        XCTAssertFalse(vm2.isProcessing)
    }

    func testSessionQueryMatchesTitlesBeyondSuggestionCap() {
        func session(_ id: String, _ title: String?) -> ChatSession {
            ChatSession(id: id, title: title, category: nil, modelId: "", createdAt: Date(), updatedAt: Date(), lastMessage: nil)
        }
        let filler = (0..<150).map { session("f\($0)", "Filler \($0)") }
        let sessions = filler + [
            session("contains", "Notes on trip planning"),
            session("words", "Planning the Kyoto trip"),
            session("exact", "Trip Planning"),
            session("prefix", "trip planning for Lisbon"),
            session("cafe", "Café recommendations"),
            session("untitled", nil),
        ]
        let ids = SessionEntityQuery.rank(sessions, matching: " trip planning ").map(\.id)
        XCTAssertEqual(ids, ["exact", "prefix", "contains", "words"])
        XCTAssertEqual(SessionEntityQuery.rank(sessions, matching: "cafe").map(\.id), ["cafe"])
        XCTAssertEqual(SessionEntityQuery.rank(sessions, matching: "filler 149").map(\.id), ["f149"])
        XCTAssertTrue(SessionEntityQuery.rank(sessions, matching: "   ").isEmpty)
    }
}
