import Foundation
import XCTest
@testable import Senko

@MainActor
final class AnthropicPlainCharacterizationTests: XCTestCase {
    override func tearDown() async throws { CharHTTPStub.deactivate() }
    private let response = #"{"role":"assistant","content":[{"type":"text","text":"A"},{"type":"text","text":"B"}],"stop_reason":"end_turn","usage":{"input_tokens":4,"output_tokens":2,"cache_read_input_tokens":3}}"#

    func testPlainImageMappingAndNonstreamingResult() async throws {
        nonisolated(unsafe) let provider = AnthropicProvider(apiKey: "key", model: .claudeHaiku45)
        CharHTTPStub.activate([.json(200, response)])
        let result = try await provider.sendMessage(messages: [.init(role: .user, content: "hi", images: [
            .init(mimeType: "image/jpg", data: Data([1])), .init(mimeType: "image/unknown", data: Data([2]))
        ])], systemPrompt: "S", maxTokens: 12, temperature: 0.2)
        XCTAssertEqual(result.text, "AB")
        XCTAssertEqual(result.stopReason, "end_turn")
        XCTAssertEqual(result.usage?.inputTokens, 4)
        XCTAssertEqual(result.usage?.cacheReadInputTokens, 3)
        let body = try XCTUnwrap(CharHTTPStub.captured.first?.json)
        XCTAssertEqual(body["temperature"] as? Double, 0.2)
        XCTAssertNil(body["thinking"])
        let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
        let blocks = try XCTUnwrap(messages.first?["content"] as? [[String: Any]])
        XCTAssertEqual(blocks.compactMap { ($0["source"] as? [String: Any])?["media_type"] as? String }, ["image/jpeg", "image/png"])
        XCTAssertEqual(blocks.last?["text"] as? String, "hi")
    }

    func testWarmupShapeAndPublicDefaults() async throws {
        nonisolated(unsafe) let provider = AnthropicProvider(apiKey: "key")
        nonisolated(unsafe) let agent = AnthropicAgentProvider(provider: provider)
        XCTAssertEqual(provider.name, "Anthropic")
        XCTAssertEqual(provider.model.id, LLMModel.claudeHaiku45.id)
        XCTAssertEqual(agent.defaultMaxTokens, 64000)
        XCTAssertTrue(agent.sendsDataToThirdParty)
        CharHTTPStub.activate([.json(200, response)])
        let usage = try await agent.sendWarmupRequest(messages: [.init(role: .user, parts: [.text("hi")])], systemPrompt: "S", tools: [])
        XCTAssertEqual(usage.inputTokens, 4)
        let body = try XCTUnwrap(CharHTTPStub.captured.first?.json)
        XCTAssertEqual(body["max_tokens"] as? Int, 1)
        XCTAssertEqual(body["temperature"] as? Double, 0)
        XCTAssertNil(body["tool_choice"])
        XCTAssertNil(body["thinking"])
        let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
        XCTAssertEqual(CharWire.canonical(messages.last ?? [:]), #"{"content":[{"text":"keepalive","type":"text"}],"role":"user"}"#)
    }
}
