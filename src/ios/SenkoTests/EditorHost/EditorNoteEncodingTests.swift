import FoundationModels
import XCTest
@testable import Senko

/// The editor note after a tool round, through each provider's history
/// encoder: it must reach the wire exactly once, after the tool results.
@MainActor
final class EditorNoteEncodingTests: XCTestCase {
    private let marker = EditorContextNote.open

    /// user → assistant tool call → tool result, then the note applied.
    private var history: [AgentMessage] {
        EditorContextNote.apply(note: "Slide 2 of 9", to: [
            AgentMessage(role: .user, parts: [.text("make slide 2 blue")]),
            AgentMessage(role: .assistant, parts: [.text("On it."),
                                                   .toolUse(id: "call_1", name: "senko_test", input: ["x": 1])]),
            AgentMessage(role: .user, parts: [.toolResult(id: "call_1", name: "senko_test",
                                                          content: "TOOL-RESULT-OK", isError: false)]),
        ])
    }

    private func json(_ value: Any) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    private func count(_ text: String) -> Int { text.components(separatedBy: marker).count - 1 }

    /// Exactly one marker, and it comes after the tool result in the encoded body.
    private func assertOnceAfterResult(_ body: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(count(body), 1, body, file: file, line: line)
        guard let note = body.range(of: marker), let result = body.range(of: "TOOL-RESULT-OK") else {
            return XCTFail("missing note or result: \(body)", file: file, line: line)
        }
        XCTAssertLessThan(result.lowerBound, note.lowerBound, body, file: file, line: line)
    }

    func testChatCompletionsKeepsNoteAfterToolReply() {
        let agent = OpenAIAgentProvider(provider: OpenAIProvider(apiKey: "k"))
        let items = agent.flattenChatCompletionsMessages(history)
        assertOnceAfterResult(json(items))
        XCTAssertEqual(items.map { $0["role"] as? String }, ["user", "assistant", "tool", "user"])
    }

    func testResponsesKeepsNoteAfterToolOutput() {
        let items = OpenAIResponsesHistoryEncoder(modelID: "gpt-4.1", providerKind: "openai-responses", supportsImages: true)
            .encode(history)
        assertOnceAfterResult(json(items))
        XCTAssertEqual(items.last?["role"] as? String, "user")
    }

    func testAnthropicMergesNoteIntoToolResultTurn() throws {
        let messages = AnthropicHistory.encode(history).messages
        let data = try JSONEncoder().encode(messages)
        assertOnceAfterResult(String(decoding: data, as: UTF8.self))
        XCTAssertEqual(messages.count, 3, "the note joins the tool-result user turn")
    }

    func testGeminiFoldsNoteIntoFunctionResponseContent() {
        let agent = GeminiAgentProvider(provider: GeminiProvider(apiKey: "k"))
        let contents = agent.contents(history)
        assertOnceAfterResult(json(contents))
        XCTAssertEqual(contents.map { $0["role"] as? String }, ["user", "model", "user"])
        let last = contents.last?["parts"] as? [[String: Any]] ?? []
        XCTAssertNotNil(last.first?["functionResponse"])
        XCTAssertTrue((last.last?["text"] as? String)?.contains(marker) == true)
    }

    func testGeminiWithoutNoteUnchanged() {
        let agent = GeminiAgentProvider(provider: GeminiProvider(apiKey: "k"))
        let plain = Array(history.prefix(3))
        XCTAssertEqual(agent.contents(plain).count, 3)
        XCTAssertEqual(count(json(agent.contents(plain))), 0)
    }

    func testAppleKeepsContinuationAndAddsNote() throws {
        var transcript = try AppleAgentProvider.transcript(messages: history, instructions: "SYS", tools: [])
        let prompt = AppleAgentProvider.takePrompt(from: &transcript, messages: history)
        XCTAssertTrue(prompt.hasPrefix(AppleAgentProvider.continuePrompt))
        XCTAssertEqual(count(prompt), 1)
        guard case .toolOutput? = transcript.last else { return XCTFail("tool output should end the transcript") }
    }

    // MARK: Anthropic cache point

    private func anthropicTurns(_ history: [AgentMessage]) throws -> [[String: Any]] {
        let data = try JSONEncoder().encode(AnthropicHistory.encode(history).messages)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
    }

    private func blocks(_ turn: [String: Any]) -> [[String: Any]] { turn["content"] as? [[String: Any]] ?? [] }

    /// The per-request note changes every request; a cache point on it would
    /// never be read back. It goes on the block before the note instead.
    func testAnthropicCachePointSkipsTheNoteAfterToolResults() throws {
        let plain = Array(history.prefix(3))
        let withNote = try anthropicTurns(history)
        let without = try anthropicTurns(plain)
        let last = blocks(try XCTUnwrap(withNote.last))
        XCTAssertEqual(last.count, 2)
        XCTAssertNil(last[1]["cache_control"], "no cache point on the note")
        XCTAssertNotNil(last[0]["cache_control"], "the tool result before it carries the cache point")
        // Removing the note block leaves exactly the no-note request.
        var stripped = withNote
        stripped[stripped.count - 1]["content"] = [last[0]]
        XCTAssertEqual(json(stripped), json(without))
    }

    func testAnthropicCachePointSkipsTheNoteOnAPlainTurn() throws {
        let plain = [
            AgentMessage(role: .user, parts: [.text("a")]),
            AgentMessage(role: .assistant, parts: [.text("b")]),
            AgentMessage(role: .user, parts: [.text("c")]),
        ]
        let withNote = try anthropicTurns(EditorContextNote.apply(note: "Slide 2 of 9", to: plain))
        let without = try anthropicTurns(plain)
        let last = blocks(try XCTUnwrap(withNote.last))
        XCTAssertEqual(last.count, 2)
        XCTAssertEqual(last[0]["text"] as? String, "c")
        XCTAssertNotNil(last[0]["cache_control"])
        XCTAssertNil(last[1]["cache_control"])
        XCTAssertNotNil(blocks(without.last!).last?["cache_control"], "no-note requests keep the point on their last block")
        var stripped = withNote
        stripped[stripped.count - 1]["content"] = [last[0]]
        XCTAssertEqual(json(stripped), json(without))
    }
}
