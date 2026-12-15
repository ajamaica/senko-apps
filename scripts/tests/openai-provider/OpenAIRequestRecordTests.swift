import Foundation
import XCTest
@testable import Senko

#if DEBUG
final class OpenAIRequestRecordTests: XCTestCase {
    private let store = LastAPIRequestBody.shared
    override func setUp() { store.setPaused(false); store.clear() }
    override func tearDown() { store.setPaused(false); store.clear() }

    func testPausedStartNeverMutatesLaterRequest() throws {
        store.setPaused(true)
        let record = OpenAIRequestRecord(URLRequest(url: URL(string: "https://example.test")!))
        store.setPaused(false)
        store.set("later", provider: "Other")
        record.append(Data("unrelated".utf8))
        record.finish()
        let entry = try XCTUnwrap(store.getAll().first)
        XCTAssertEqual(entry.requestBody, "later")
        XCTAssertNil(entry.responseBody)
        XCTAssertNil(entry.durationMs)
    }

    func testLargeMediaCaptureIsBoundedAndDoesNotParseUsage() throws {
        var request = URLRequest(url: URL(string: "https://example.test")!)
        request.httpBody = Data(repeating: 97, count: 2 * LastAPIRequestBody.requestBodyLimit)
        let record = OpenAIRequestRecord(request)
        record.append(Data(repeating: 98, count: 2 * LastAPIRequestBody.responseBodyLimit))
        record.append(Data(#"{"usage":{"input_tokens":10,"output_tokens":4}}"#.utf8))
        record.finish()
        let entry = try XCTUnwrap(store.getAll().first)
        XCTAssertLessThanOrEqual(entry.requestBody.utf8.count, LastAPIRequestBody.requestBodyLimit)
        XCTAssertTrue(entry.requestBody.contains("truncated: 1048576 bytes"))
        XCTAssertEqual(entry.responseBody, String(repeating: "b", count: LastAPIRequestBody.responseBodyLimit))
        XCTAssertNil(entry.usage)
        XCTAssertNotNil(entry.durationMs)
    }

    @MainActor
    func testLargeNonstreamingAnswerKeepsDecodedUsage() async throws {
        defer { CharHTTPStub.deactivate() }
        for responses in [false, true] {
            store.clear()
            nonisolated(unsafe) let provider = OpenAIProvider(apiKey: "key")
            provider.forceResponsesAPI = responses
            let text = String(repeating: "x", count: LastAPIRequestBody.responseBodyLimit + 1024)
            let object: [String: Any] = responses
                ? ["output": [["type": "message", "content": [["type": "output_text", "text": text]]]], "usage": ["input_tokens": 12, "output_tokens": 34]]
                : ["choices": [["message": ["content": text]]], "usage": ["prompt_tokens": 12, "completion_tokens": 34]]
            let body = String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
            CharHTTPStub.activate([.json(200, body)])
            let answer = try await provider.sendMessage(messages: [.init(role: .user, content: "hi")], systemPrompt: nil, maxTokens: 100, temperature: nil)
            XCTAssertEqual(answer.text, text)
            let entry = try XCTUnwrap(store.getAll().first)
            XCTAssertLessThanOrEqual(entry.responseBody?.utf8.count ?? 0, LastAPIRequestBody.responseBodyLimit)
            XCTAssertEqual(entry.usage?.inputTokens, 12)
            XCTAssertEqual(entry.usage?.outputTokens, 34)
            CharHTTPStub.deactivate()
        }
    }

    func testUsageStillArrivesAfterStreamPreviewFills() throws {
        let record = OpenAIRequestRecord(URLRequest(url: URL(string: "https://example.test")!))
        record.append(String(repeating: "a", count: LastAPIRequestBody.responseBodyLimit))
        record.append(#"data: {"usage":{"prompt_tokens":10,"completion_tokens":4}}"#)
        record.finish()
        let entry = try XCTUnwrap(store.getAll().first)
        XCTAssertEqual(entry.responseBody?.utf8.count, LastAPIRequestBody.responseBodyLimit)
        XCTAssertEqual(entry.usage?.inputTokens, 10)
        XCTAssertEqual(entry.usage?.outputTokens, 4)
    }
}
#endif
