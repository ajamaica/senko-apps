import XCTest
@testable import Senko

/// Fix round 2 (review N1): stored history can hold user messages back to back (prompts queued together, a Send
/// after a Stop). Every request reaches a provider with those turns merged, so roles alternate, except where the
/// provider's own encoder already merges (Anthropic).
final class AgentHistoryTurnsTests: XCTestCase {
    private typealias M = AgentMessage
    private let picture = Data([0x89, 0x50, 0x4E, 0x47])

    private func shape(_ messages: [M]) -> [String] {
        messages.map { message in
            message.role.rawValue + ":" + message.parts.map { part -> String in
                switch part {
                case .text(let text): return "text(\(text))"
                case .imageData: return "image"
                case .toolUse(let id, _, _): return "use(\(id))"
                case .toolResult(let id, _, _, _, _, _, _, _): return "result(\(id))"
                }
            }.joined(separator: ",")
        }
    }

    private func history(_ queued: [[AgentContentPart]]) -> [M] {
        [M(role: .user, parts: [.text("first")]), M(role: .assistant, parts: [.text("answer")])]
            + queued.map { M(role: .user, parts: $0) }
    }

    func testTwoQueuedPromptsBecomeOneTurn() {
        let merged = AgentHistoryTurns.mergingConsecutiveUserTurns(history([[.text("one")], [.text("two")]]))
        XCTAssertEqual(shape(merged), ["user:text(first)", "assistant:text(answer)", "user:text(one\n\ntwo)"])
    }

    func testThreeQueuedPromptsWithAttachmentsKeepTheirOrder() {
        let merged = AgentHistoryTurns.mergingConsecutiveUserTurns(history([
            [.text("files:"), .imageData(data: picture, mimeType: "image/png"), .text("one")],
            [.text("two")],
            [.imageData(data: picture, mimeType: "image/png")],
        ]))
        XCTAssertEqual(shape(merged), ["user:text(first)", "assistant:text(answer)",
                                       "user:text(files:),image,text(one\n\ntwo),image"])
    }

    func testATurnCarryingToolResultsIsNeverMerged() {
        let messages = [
            M(role: .assistant, parts: [.toolUse(id: "t1", name: "run", input: [:])]),
            M(role: .user, parts: [.toolResult(id: "t1", name: "run", content: "out", isError: false)]),
            M(role: .user, parts: [.text("queued")]),
            M(role: .user, parts: [.text("and more")]),
        ]
        XCTAssertEqual(shape(AgentHistoryTurns.mergingConsecutiveUserTurns(messages)),
                       ["assistant:use(t1)", "user:result(t1)", "user:text(queued\n\nand more)"])
    }

    func testAlternatingHistoryIsLeftAlone() {
        let messages = history([[.text("one")]])
        XCTAssertEqual(shape(AgentHistoryTurns.mergingConsecutiveUserTurns(messages)), shape(messages))
    }

    /// The request path: every provider gets the merged history unless its encoder merges by itself.
    func testTheRequestMergesForEveryProviderButAnthropic() async throws {
        let provider = ScriptedAgentProvider(model: LLMModel(id: "m", displayName: "m", provider: "p"))
        provider.script(.reply(AgentScript.text("ok") + [AgentScript.endTurn]))
        let stream = try await provider.streamAgentMessage(messages: history([[.text("one")], [.text("two")], [.text("three")]]),
                                                           systemPrompt: nil, tools: [], maxTokens: 100, thinkingLevel: .off)
        for try await _ in stream {}
        XCTAssertEqual(shape(provider.requests[0].messages),
                       ["user:text(first)", "assistant:text(answer)", "user:text(one\n\ntwo\n\nthree)"])
    }

    /// The local model's flattening and the OpenAI-compatible encoder see one user turn after the merge.
    func testLocalAndOpenAICompatibleRequestsAlternate() {
        let merged = AgentHistoryTurns.mergingConsecutiveUserTurns(history([[.text("one")], [.text("two")]]))
        XCTAssertEqual(LocalChatMessage.flatten(merged).map(\.role), [.user, .assistant, .user])
        let encoder = OpenAIChatHistoryEncoder(supportsImages: true, includeReasoning: false, injectReasoningPlaceholder: false,
                                               forbidReasoningField: false, encryptedReasoningMarker: "\u{FEFF}", maximumIDLength: 40)
        let roles = encoder.encode(merged) { _ in "" }.compactMap { $0["role"] as? String }
        XCTAssertEqual(roles, ["user", "assistant", "user"])
    }
}
