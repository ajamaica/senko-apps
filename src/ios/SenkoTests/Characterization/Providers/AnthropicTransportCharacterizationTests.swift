import Foundation
import SwiftAnthropic
import XCTest
@testable import Senko

@MainActor
final class AnthropicTransportCharacterizationTests: XCTestCase {
    override func tearDown() async throws { CharHTTPStub.deactivate() }
    private func request(_ body: String) -> NSMutableURLRequest {
        let request = NSMutableURLRequest(url: URL(string: "https://relay.example/v1/messages")!)
        request.httpBody = Data(body.utf8)
        return request
    }
    private func object(_ request: NSMutableURLRequest) throws -> [String: Any] {
        try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
    }
    nonisolated private func httpRequest() -> sending HTTPRequest {
        HTTPRequest(url: URL(string: "https://relay.example/v1/messages")!, method: .post,
            headers: ["x-api-key": "key", "Content-Type": "application/json"],
            body: Data(#"{"model":"claude-3-7-sonnet","max_tokens":2000,"messages":[{"role":"assistant","content":"answer"},{"role":"user","content":[{"type":"tool_result","tool_use_id":"same","content":"result","cache_control":{"type":"ephemeral"}}]}]}"#.utf8))
    }

    func testMaterializeAndSortStreamedBody() throws {
        let request = request("{}")
        request.httpBody = nil
        request.httpBodyStream = InputStream(data: Data(#"{"z":2,"a":1}"#.utf8))
        RequestBodyPatcher.materializeBodyStream(request)
        RequestBodyPatcher.normalizeKeyOrder(in: request)
        XCTAssertEqual(String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self), #"{"a":1,"z":2}"#)
    }

    func testToolsAndTTLRespectExistingValues() throws {
        let request = request(#"{"tools":[{"name":"a","eager_input_streaming":false},{"name":"b","cache_control":{"type":"ephemeral","ttl":"5m"}}],"system":[{"type":"text","text":"S","cache_control":{"type":"ephemeral"}}],"messages":[{"role":"user","content":[{"type":"text","text":"U","cache_control":{"type":"ephemeral","ttl":"5m"}}]}]}"#)
        RequestBodyPatcher.injectToolsCacheControl(into: request)
        RequestBodyPatcher.injectEagerInputStreaming(into: request)
        RequestBodyPatcher.injectCacheTTL(into: request, options: .init(extendedCacheTTL: true))
        let body = try object(request)
        let tools = try XCTUnwrap(body["tools"] as? [[String: Any]])
        XCTAssertEqual(tools[0]["eager_input_streaming"] as? Bool, false)
        XCTAssertEqual(tools[1]["eager_input_streaming"] as? Bool, true)
        XCTAssertEqual((tools[1]["cache_control"] as? [String: String])?["ttl"], "5m")
        let system = try XCTUnwrap(body["system"] as? [[String: Any]])
        XCTAssertEqual((system[0]["cache_control"] as? [String: String])?["ttl"], "1h")
        let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
        let blocks = try XCTUnwrap(messages[0]["content"] as? [[String: Any]])
        XCTAssertEqual((blocks[0]["cache_control"] as? [String: String])?["ttl"], "5m")
    }

    func testThinkingMergesOutputConfigAndDeduplicatesBeta() throws {
        let request = request(#"{"model":"claude-opus-4-7","temperature":0.2,"output_config":{"format":"json"}}"#)
        request.setValue("custom,effort-2025-11-24", forHTTPHeaderField: "anthropic-beta")
        let options = RequestBodyPatcher.Options(thinkingEffort: "high", thinkingDisabled: true)
        RequestBodyPatcher.injectThinkingConfig(into: request, options: options)
        RequestBodyPatcher.injectThinkingConfig(into: request, options: options)
        let body = try object(request)
        XCTAssertEqual(CharWire.canonical(body["thinking"] ?? NSNull()), #"{"display":"summarized","type":"adaptive"}"#)
        XCTAssertEqual(body["output_config"] as? [String: String], ["format": "json", "effort": "high"])
        XCTAssertNil(body["temperature"])
        XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-beta"), "custom,effort-2025-11-24")
    }

    func testToolResultImagesAndEchoRemainRequestScoped() throws {
        let request = request(#"{"messages":[{"role":"assistant","content":"answer"},{"role":"assistant","content":[{"type":"thinking","thinking":"existing"},{"type":"text","text":"answer2"}]},{"role":"user","content":[{"type":"tool_result","tool_use_id":"a","content":""},{"type":"tool_result","tool_use_id":"b","content":"result"}]}]}"#)
        let options = RequestBodyPatcher.Options(toolResultImages: ["a": (Data([1]), "image/png"), "b": (Data([2]), "image/jpeg")], reasoningHistory: ["reason", "ignored"], injectReasoningPlaceholder: true)
        RequestBodyPatcher.patchToolResultsWithImages(into: request, options: options)
        RequestBodyPatcher.injectThinkingBlocksForCompatProxy(into: request, options: options)
        let messages = try XCTUnwrap(try object(request)["messages"] as? [[String: Any]])
        let first = try XCTUnwrap(messages[0]["content"] as? [[String: Any]])
        XCTAssertEqual(first[0]["thinking"] as? String, "reason")
        let second = try XCTUnwrap(messages[1]["content"] as? [[String: Any]])
        XCTAssertEqual(second.count, 2)
        XCTAssertEqual(second[0]["thinking"] as? String, "existing")
        let results = try XCTUnwrap(messages[2]["content"] as? [[String: Any]])
        XCTAssertEqual(results[0]["tool_use_id"] as? String, "a")
        XCTAssertEqual(results[1]["tool_use_id"] as? String, "b")
        let firstImage = try XCTUnwrap(results[0]["content"] as? [[String: Any]])
        let secondImage = try XCTUnwrap(results[1]["content"] as? [[String: Any]])
        XCTAssertEqual(firstImage.count, 1)
        XCTAssertEqual(firstImage[0]["type"] as? String, "image")
        XCTAssertEqual(firstImage[0]["source"] as? [String: String], ["type": "base64", "media_type": "image/png", "data": "AQ=="])
        XCTAssertEqual(secondImage[0]["type"] as? String, "image")
        XCTAssertEqual(secondImage[0]["source"] as? [String: String], ["type": "base64", "media_type": "image/jpeg", "data": "Ag=="])
        XCTAssertEqual(secondImage.last?["text"] as? String, "result")
    }

    func testEveryClientKeepsOptionsAcrossNestedCallsAndRetries() async throws {
        let clients: [any HTTPClient] = [EagerStreamingHTTPClient(), DualAuthHTTPClient(), OAuthHTTPClient(tokenProvider: { "token" })]
        for client in clients {
            nonisolated(unsafe) let client = client
            let options = RequestBodyPatcher.Options(extendedCacheTTL: true, thinkingBudget: 1024,
                reasoningHistory: ["private A"], injectReasoningPlaceholder: true)
            CharHTTPStub.activate([.json(200, "{}")])
            try await RequestBodyPatcher.$currentOptions.withValue(options) {
                _ = try await RequestBodyPatcher.$currentOptions.withValue(.init()) { try await client.data(for: httpRequest()) }
                for _ in 0..<2 { _ = try await client.data(for: httpRequest()) }
            }
            let requests = CharHTTPStub.captured
            XCTAssertEqual(requests.count, 3)
            XCTAssertEqual(requests[0].timeout, 60)
            XCTAssertFalse(requests[0].bodyText.contains("private A"))
            XCTAssertFalse(requests[0].bodyText.contains("1h"))
            for request in requests.dropFirst() {
                XCTAssertTrue(request.bodyText.contains("private A"))
                XCTAssertTrue(request.bodyText.contains("1h"))
                XCTAssertTrue(request.bodyText.contains("budget_tokens"))
                XCTAssertFalse(request.headers.keys.contains { $0.lowercased().hasPrefix("x-senko-") })
            }
            CharHTTPStub.deactivate()
        }
    }

    func testCancellingActiveStreamStopsNetwork() async throws {
        nonisolated(unsafe) let client = EagerStreamingHTTPClient()
        CharHTTPStub.activate([.hang(status: 200, headers: ["Content-Type": "text/event-stream"],
            chunks: [Data("data: first\n\n".utf8)])])
        let (stream, _) = try await client.bytes(for: httpRequest())
        guard case .lines(let lines) = stream else { return XCTFail("Expected line stream") }
        let received = expectation(description: "first line")
        let consumer = Task {
            do {
                for try await line in lines {
                    if line == "data: first" { received.fulfill() }
                }
            } catch {}
        }
        await fulfillment(of: [received], timeout: 2)
        consumer.cancel()
        await consumer.value
        for _ in 0..<100 {
            if CharHTTPStub.stopCount > 0 { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertGreaterThan(CharHTTPStub.stopCount, 0)
    }

    func testCancellationDuringOAuthFetchDoesNotSendRequest() async throws {
        let started = expectation(description: "token lookup started")
        let finished = expectation(description: "token lookup returned")
        let gate = TokenGate()
        nonisolated(unsafe) let client = OAuthHTTPClient(tokenProvider: {
            started.fulfill()
            await gate.wait()
            finished.fulfill()
            return "token"
        })
        CharHTTPStub.activate([.json(200, "{}")])
        let task = Task { _ = try await client.data(for: httpRequest()) }
        await fulfillment(of: [started], timeout: 2)
        task.cancel()
        do { _ = try await task.value; XCTFail("Expected cancellation") } catch {}
        await gate.open()
        await fulfillment(of: [finished], timeout: 2)
        XCTAssertTrue(CharHTTPStub.captured.isEmpty)
    }

    private actor TokenGate {
        private var continuation: CheckedContinuation<Void, Never>?
        private var released = false
        func wait() async {
            if released { return }
            await withCheckedContinuation { continuation = $0 }
        }
        func open() {
            released = true
            continuation?.resume()
            continuation = nil
        }
    }
}
