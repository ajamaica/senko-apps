import XCTest
@testable import Senko

@MainActor final class ConversationLocalRoutingTests: XCTestCase {
    func testAppleLocalFailureNeverOpensAnotherGroupProvider() async throws {
        let h = AgentLoopHarness()
        await h.start(models: 2, fallback: .always)
        let vm = h.vm!
        let provider = AppleAgentProvider(model: LLMModel(id: AppleAI.localID, displayName: "Local fixture", provider: "Apple"))
        let reply = ChatMessage(role: .assistant, content: "")
        vm.messages = [reply]
        var group: String? = h.groupId
        var entry: String? = h.entries[0].id
        var threw = false
        do {
            // This local text-only provider rejects image history before generation.
            // On a simulator without Apple Intelligence, availability fails earlier.
            _ = try await vm.streamWithGroupFallback(provider: provider,
                messages: [AgentMessage(role: .user, parts: [.imageData(data: Data([0]), mimeType: "image/png")])],
                baseSystemPrompt: "fixture", systemPrompt: "fixture", tools: [], model: provider.model,
                lastContextTokens: 0, chatMessage: reply, activeGroupId: &group, activeEntryId: &entry)
        } catch { threw = true }
        XCTAssertTrue(threw)
        XCTAssertNil(group)
        XCTAssertEqual(h.providers.map { $0.requests.count }, [0, 0])
        XCTAssertTrue(vm.fallbackReasons.isEmpty)
        await h.stop()
    }
}
