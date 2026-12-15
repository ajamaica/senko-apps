import XCTest
@testable import Senko

#if DEBUG
final class ProviderRequestCaptureTests: XCTestCase {
    private func capture() -> LastAPIRequestBody {
        var tick = 0.0
        return LastAPIRequestBody(now: { tick += 1; return Date(timeIntervalSinceReferenceDate: tick) })
    }

    func testRingKeepsFiveNewestOldestFirst() {
        let store = capture()
        for index in 1...7 { store.set("body \(index)", provider: "P") }
        XCTAssertEqual(store.getAll().map(\.requestBody), (3...7).map { "body \($0)" })
    }

    func testTaggedEntryOutlivesTheRingAndTagLatestMarksNewest() {
        let store = capture()
        store.set("titled", provider: "P", tag: "title")
        store.set("compact me", provider: "P")
        store.tagLatest("compact")
        for index in 1...5 { store.set("later \(index)", provider: "P") }
        let all = store.getAll()
        XCTAssertEqual(all.count, 7)
        XCTAssertEqual(all.prefix(2).map(\.requestBody), ["titled", "compact me"])
        XCTAssertEqual(all.prefix(2).map(\.tag), ["title", "compact"])
    }

    func testHandlesAddressTheirOwnEntry() {
        let store = capture()
        let first = store.set("first", provider: "A")
        let second = store.set("second", provider: "B")
        store.setRequestMeta(url: "https://a.test/v1", method: "POST", headers: ["X": "1"], on: first)
        store.setHTTPResponse(statusCode: 200, headers: ["Y": "2"], on: first)
        store.appendResponseBody("hello ", on: first)
        store.appendResponseBody("world", on: first)
        store.setHTTPResponse(statusCode: 500, headers: nil, on: second)
        store.updateLatest(usage: CapturedUsage(inputTokens: 1, outputTokens: 2, cacheCreationTokens: 3, cacheReadTokens: 4), durationMs: 9)
        let all = store.getAll()
        XCTAssertEqual(all[0].requestURL, "https://a.test/v1")
        XCTAssertEqual(all[0].requestMethod, "POST")
        XCTAssertEqual(all[0].responseStatusCode, 200)
        XCTAssertEqual(all[0].responseBody, "hello world")
        XCTAssertNil(all[0].usage)
        XCTAssertEqual(all[1].responseStatusCode, 500)
        XCTAssertEqual(all[1].durationMs, 9)
        XCTAssertEqual(all[1].usage?.cacheReadTokens, 4)
    }

    func testPauseCapturesNothingAndChangesNothing() {
        let store = capture()
        let entry = store.set("kept", provider: "P")
        store.setPaused(true)
        XCTAssertTrue(store.isPaused)
        XCTAssertNil(store.set("dropped", provider: "P"))
        store.tagLatest("x")
        store.updateLatest(usage: nil, durationMs: 5)
        store.appendResponseBody("ignored", on: entry)
        store.setPaused(false)
        XCTAssertEqual(store.getAll().map(\.requestBody), ["kept"])
        XCTAssertNil(store.getAll()[0].tag)
        XCTAssertNil(store.getAll()[0].durationMs)
        XCTAssertNil(store.getAll()[0].responseBody)
        store.clear()
        XCTAssertTrue(store.getAll().isEmpty)
    }

    func testOlderRequestCompletionDoesNotOverwriteNewerReceipt() throws {
        let store = capture()
        let first = try XCTUnwrap(store.set("first", provider: "A"))
        let second = try XCTUnwrap(store.set("second", provider: "B"))
        store.update(usage: CapturedUsage(inputTokens: 1, outputTokens: 2, cacheCreationTokens: 0, cacheReadTokens: 0), durationMs: 12, on: second)
        store.update(usage: CapturedUsage(inputTokens: 5, outputTokens: 6, cacheCreationTokens: 0, cacheReadTokens: 0), durationMs: 90, on: first)
        let entries = store.getAll()
        XCTAssertEqual(entries.map(\.durationMs), [90, 12])
        XCTAssertEqual(entries.map { $0.usage?.inputTokens }, [5, 1])
    }

    func testBodiesAreCappedOnCharacterBoundaries() {
        let store = capture()
        let big = String(repeating: "é", count: LastAPIRequestBody.requestBodyLimit)
        let entry = store.set(big, provider: "P")
        let body = store.getAll()[0].requestBody
        XCTAssertTrue(body.contains("[truncated: \(big.utf8.count) bytes in total]"))
        XCTAssertLessThanOrEqual(body.utf8.count, LastAPIRequestBody.requestBodyLimit + 64)
        store.appendResponseBody(String(repeating: "x", count: LastAPIRequestBody.responseBodyLimit - 1), on: entry)
        store.appendResponseBody("éé", on: entry)
        XCTAssertEqual(store.getAll()[0].responseBody?.utf8.count, LastAPIRequestBody.responseBodyLimit - 1)
        XCTAssertEqual(LastAPIRequestBody.prefix("aé b", maxBytes: 2), "a")
    }

    func testFormattedHidesCredentialsAndReparsesAnthropicUsage() {
        let store = capture()
        let entry = store.set("{\"model\":\"m\"}", provider: "Anthropic")
        store.setRequestMeta(url: "https://api.test/v1/messages", method: "POST",
                             headers: ["Authorization": "Bearer secret", "x-api-key": "k", "anthropic-version": "2023-06-01"], on: entry)
        store.setHTTPResponse(statusCode: 200, headers: nil, on: entry)
        store.appendResponseBody("""
            event: message_start
            data: {"type":"message_start","message":{"usage":{"input_tokens":10,"cache_creation_input_tokens":2,"cache_read_input_tokens":3,"output_tokens":1}}}

            event: message_delta
            data: {"type":"message_delta","usage":{"output_tokens":4}}

            event: message_delta
            data: {"type":"message_delta","usage":{"output_tokens":7}}

            """, on: entry)
        store.updateLatest(usage: CapturedUsage(inputTokens: 99, outputTokens: 99, cacheCreationTokens: 99, cacheReadTokens: 99), durationMs: 120)
        let text = store.getAll()[0].formatted(index: 3)
        let header = text.components(separatedBy: "\n")[0]
        XCTAssertTrue(header.hasPrefix("#3 Anthropic "), header)
        XCTAssertTrue(header.hasSuffix(" 120ms HTTP 200 in=10 out=7 cache_create=2 cache_read=3"), header)
        XCTAssertTrue(text.contains("POST https://api.test/v1/messages"))
        XCTAssertTrue(text.contains("anthropic-version: 2023-06-01"))
        XCTAssertFalse(text.contains("secret"))
        XCTAssertFalse(text.lowercased().contains("x-api-key"))
    }

    func testOutOfRangeOrOddUsageNumbersReadAsZero() {
        let body = """
            data: {"type":"message_start","message":{"usage":{"input_tokens":1e100,"cache_creation_input_tokens":2.5,"cache_read_input_tokens":true,"output_tokens":null}}}
            data: {"type":"message_delta","usage":{"output_tokens":-1e300}}
            data: not json
            """
        let usage = CapturedAPIRequest.anthropicStreamUsage(in: body)
        XCTAssertEqual(usage, CapturedUsage(inputTokens: 0, outputTokens: 0, cacheCreationTokens: 0, cacheReadTokens: 0))
        XCTAssertNil(CapturedAPIRequest.anthropicStreamUsage(in: "data: {}"))
    }

    func testEveryExportLeavesOutAzureKeysQueryKeysAndCookies() throws {
        let store = capture()
        let entry = store.set("{}", provider: "OpenAI")
        store.setRequestMeta(url: "https://res.openai.azure.com/openai/v1/chat?api-version=2024&key=QUERYSECRET", method: "POST",
                             headers: ["api-key": "AZURESECRET", "X-Goog-Api-Key": "GOOGSECRET", "Cookie": "c=COOKIESECRET",
                                       "Proxy-Authorization": "PROXYSECRET", "Accept": "json"], on: entry)
        store.setHTTPResponse(statusCode: 200, headers: ["Set-Cookie": "s=SETCOOKIESECRET", "x-request-id": "r1"], on: entry)
        let request = store.getAll()[0]

        let text = request.formatted(index: 1)
        for secret in ["AZURESECRET", "GOOGSECRET", "COOKIESECRET", "PROXYSECRET", "QUERYSECRET"] {
            XCTAssertFalse(text.contains(secret), "formatted leaks \(secret)")
        }
        XCTAssertFalse(text.lowercased().contains("api-key:"))
        XCTAssertTrue(text.contains("Accept: json"))
        XCTAssertTrue(text.contains("api-version=2024"))

        XCTAssertEqual(request.redactedRequestHeaders?["api-key"], "<redacted>")
        XCTAssertEqual(request.redactedRequestHeaders?["Accept"], "json")
        XCTAssertEqual(request.redactedResponseHeaders, ["Set-Cookie": "<redacted>", "x-request-id": "r1"])
        let url = try XCTUnwrap(request.redactedRequestURL.flatMap(URLComponents.init(string:)))
        XCTAssertEqual(url.queryItems, [URLQueryItem(name: "api-version", value: "2024"), URLQueryItem(name: "key", value: "<redacted>")])
        XCTAssertEqual(CapturedAPIRequest.redactingQuery("not a url %%"), "not a url %%")
        XCTAssertEqual(CapturedAPIRequest.redactingQuery("https://a.test/x?y=1"), "https://a.test/x?y=1")
    }

    func testRedactedHeadersMaskEveryCredential() {
        var request = CapturedAPIRequest(id: UUID(), provider: "P", timestamp: Date(), requestBody: "")
        XCTAssertNil(request.redactedRequestHeaders)
        request.requestHeaders = ["Authorization": "Bearer a", "X-Goog-Api-Key": "b", "Cookie": "c", "Accept": "json"]
        XCTAssertEqual(request.redactedRequestHeaders, ["Authorization": "<redacted>", "X-Goog-Api-Key": "<redacted>",
                                                         "Cookie": "<redacted>", "Accept": "json"])
    }
}
#endif
