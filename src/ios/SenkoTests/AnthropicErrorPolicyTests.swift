import Foundation
import XCTest
#if !SWIFT_PACKAGE
@testable import Senko
#endif

final class AnthropicErrorPolicyTests: XCTestCase {
    private struct DescribedError: Error, CustomStringConvertible {
        let description: String
    }

    private func mapped(_ description: String, body: String? = nil) -> Senko.LLMError {
        AnthropicErrorPolicy.map(DescribedError(description: description)) { body }
    }

    private func assertProvider(_ error: Senko.LLMError, _ message: String,
                                file: StaticString = #filePath, line: UInt = #line) {
        guard case Senko.LLMError.providerError(let actual) = error else {
            return XCTFail("Expected provider error, got \(error)", file: file, line: line)
        }
        XCTAssertEqual(actual, message, file: file, line: line)
    }

    func testCancellationMapsToCancelled() {
        let result = AnthropicProvider(apiKey: "test-key").mapError(CancellationError())
        guard case Senko.LLMError.cancelled = result else { return XCTFail("\(result)") }
    }

    func testURLCancellationMapsToCancelled() {
        let result = AnthropicProvider(apiKey: "test-key").mapError(NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled))
        guard case Senko.LLMError.cancelled = result else { return XCTFail("\(result)") }
    }

    func testEveryOtherURLErrorPreservesIdentity() {
        for code in [NSURLErrorTimedOut, NSURLErrorCannotFindHost, 401, 429, 500, 123] {
            let original = NSError(domain: NSURLErrorDomain, code: code)
            let result = AnthropicProvider(apiKey: "test-key").mapError(original)
            guard case Senko.LLMError.networkError(let underlying) = result else { return XCTFail("\(result)") }
            XCTAssertTrue(underlying as NSError === original)
        }
    }

    /// The body is read from the failed response the error carries, and the
    /// error classifies as the SDK's own error for that status would.
    func testFailedResponseCarriesItsOwnBody() {
        let body = Data(#"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#.utf8)
        let failure = AnthropicHTTPFailure(status: 401, body: body, streaming: true)
        XCTAssertEqual(String(describing: failure), #"responseUnsuccessful(description: "status code 401")"#)
        guard case Senko.LLMError.invalidAPIKey(let detail) = AnthropicProvider(apiKey: "test-key").mapError(failure) else {
            return XCTFail("authentication expected")
        }
        XCTAssertEqual(detail, "[authentication_error] invalid x-api-key")
        let whole = AnthropicHTTPFailure(status: 400, body: Data(#"{"type":"error","error":{"type":"invalid_request_error","message":"bad"}}"#.utf8),
                                         streaming: false)
        XCTAssertEqual(String(describing: whole), #"responseUnsuccessful(description: "status code 400bad")"#)
        // Any other error has no body of its own.
        assertProvider(AnthropicProvider(apiKey: "test-key").mapError(DescribedError(description: "ordinary")), "ordinary")
    }

    func testAuthenticationWinsOverRateAndTransientSubstrings() {
        for text in ["authentication rate 500", "401 429 503", "x4010", "reauthentication"] {
            let result = mapped(text)
            guard case Senko.LLMError.invalidAPIKey(let detail) = result else { return XCTFail("\(result)") }
            XCTAssertEqual(detail, text)
        }
        assertProvider(mapped("Authentication AUTHENTICATION"), "Authentication AUTHENTICATION")
    }

    func testRateWinsOverTransientAndConsumesCapturedBody() {
        for text in ["429 500", "RATE 503", "separate", "x4290", "corporate"] {
            let result = mapped(text, body: #"{"type":"error","error":{"type":"x","message":"captured"}}"#)
            guard case Senko.LLMError.rateLimited = result else { return XCTFail("\(result)") }
        }
    }

    /// A context rejection quotes token counts, and a count holding 429, 401
    /// or 503 used to be read as a rate limit, a bad key or an outage. It
    /// stays a provider error the chat answers with a compaction.
    func testContextRejectionIsNeverReclassifiedByItsTokenCounts() {
        for count in ["214290", "240112", "250300", "215003"] {
            let text = #"responseUnsuccessful(description: "status code 400 prompt is too long: \#(count) tokens > 200000 maximum")"#
            let result = mapped(text)
            assertProvider(result, "[400] prompt is too long: \(count) tokens > 200000 maximum")
            XCTAssertTrue(result.isContextTooLarge)
        }
        let body = #"{"error":{"type":"invalid_request_error","message":"prompt is too long: 214290 tokens > 200000 maximum"}}"#
        let fromBody = mapped("status code 400", body: body)
        assertProvider(fromBody, "[invalid_request_error] prompt is too long: 214290 tokens > 200000 maximum")
        XCTAssertTrue(fromBody.isContextTooLarge)
        // Anything else worded in tokens keeps its classification.
        guard case Senko.LLMError.rateLimited = mapped("status code 429 rate limit of 200000 tokens per minute") else { return XCTFail("rate limit expected") }
    }

    func testEveryTransientCodeMatchesAnywhere() {
        for code in ["500", "502", "503", "504", "529"] {
            let text = "prefix\(code)0suffix"
            let result = mapped(text)
            guard case Senko.LLMError.transientError(let message) = result else { return XCTFail("\(result)") }
            XCTAssertEqual(message, text)
        }
        for code in ["501", "505", "528", "530"] { assertProvider(mapped(code), code) }
    }

    func testCapturedBodyChangesMessageButNeverClassification() {
        let body = #"{"error":{"type":"authentication","message":"401 429 500"}}"#
        assertProvider(mapped("ordinary failure", body: body), "[authentication] 401 429 500")
        for text in ["401", "500"] {
            let result = mapped(text, body: #"{"type":"error","error":{"type":"x","message":"ordinary failure"}}"#)
            switch result {
            case Senko.LLMError.invalidAPIKey(let message), Senko.LLMError.transientError(let message):
                XCTAssertEqual(message, "[x] ordinary failure")
            default: XCTFail("\(result)")
            }
        }
    }

    func testNoLLMErrorPassthrough() {
        let original: Senko.LLMError = .cancelled
        assertProvider(AnthropicErrorPolicy.map(original) { #"{"error":{"type":"x","message":"replacement"}}"# }, "[x] replacement")
        let key: Senko.LLMError = .invalidAPIKey(detail: "custom")
        assertProvider(AnthropicProvider(apiKey: "test-key").mapError(key), String(describing: key))
    }

    func testBodyDictionaryAndProxyPrecedence() {
        let cases = [
            (#"{"error":{"type":"invalid_request_error","message":"bad"},"message":"ignored"}"#, "[invalid_request_error] bad"),
            (#"{"error":{"message":"bad"}}"#, "[error] bad"),
            (#"{"error":{"type":42,"message":"bad"}}"#, "[error] bad"),
            (#"{"error":{"type":"","message":""}}"#, "[] "),
            (#"{"error":{"message":""}}"#, "[error] "),
        ]
        for (body, expected) in cases {
            XCTAssertEqual(AnthropicProvider.extractMessageFromBody(body), expected)
        }
    }

    func testBodyInvalidJSONAndNonObjectsFallBack() {
        for body in [nil, "", "not json", "[1,2]", "null", "42", "true", #""string""#] as [String?] {
            XCTAssertNil(AnthropicProvider.extractMessageFromBody(body))
            assertProvider(mapped("fallback", body: body), "fallback")
        }
    }

    /// Only the documented shape is shown: any other body, a proxy's string
    /// error included, is not (it can echo the request).
    func testBodiesOutsideTheDocumentedShapeAreNotShown() {
        for body in ["{}", " { \"message\" : \"raw\" } ", #"{"error":42}"#, #"{"error":{"message":null}}"#, #"{"error":[]}"#,
                     #"{"error":""}"#, #"{"error":"proxy"}"#, #"{"x":"short"}"#] {
            XCTAssertNil(AnthropicProvider.extractMessageFromBody(body), body)
        }
    }

    func testLongRecognizedMessagesAreCapped() {
        let message = String(repeating: "x", count: 600)
        XCTAssertEqual(AnthropicProvider.extractMessageFromBody("{\"error\":{\"message\":\"\(message)\"}}"),
                       "[error] " + String(repeating: "x", count: ProviderErrorText.messageLimit))
    }

    func testSDKStatusAndWhitespaceParsing() {
        let cases = [
            (#"responseUnsuccessful(description: "status code 400bad")"#, "[400] bad"),
            (#"responseUnsuccessful(description: "status code 401")"#, "HTTP 401"),
            ("responseUnsuccessful(description: \"status code 500 \t \u{a0}\")", "HTTP 500"),
            ("responseUnsuccessful(description: \"status code 503 \n message \n\")", "[503] \n message \n"),
            (#"responseUnsuccessful(description: "status code 123456789oops")"#, "[123456789] oops"),
        ]
        for (source, expected) in cases { XCTAssertEqual(AnthropicProvider.extractAPIErrorMessage(from: source), expected) }
    }

    func testSDKFirstMatchMultilineAndUnicode() {
        let source = "前🙂 responseUnsuccessful(description:\n\"status code 400錯誤 👩🏽‍💻\nline two\") responseUnsuccessful(description: \"second\")"
        XCTAssertEqual(AnthropicProvider.extractAPIErrorMessage(from: source), "[400] 錯誤 👩🏽‍💻\nline two")
        XCTAssertEqual(AnthropicProvider.extractAPIErrorMessage(from: #"responseUnsuccessful(description: "no code 🙂")"#), "no code 🙂")
    }

    func testSDKMissingOrEmptyCapturesKeepOriginalDescription() {
        for source in ["", "ordinary", #"responseUnsuccessful(description: "")"#, #"responseUnsuccessful(description: "unterminated"#, #"responseUnsuccessful(description:"x")"#] {
            let expected = source == #"responseUnsuccessful(description:"x")"# ? "x" : source
            XCTAssertEqual(AnthropicProvider.extractAPIErrorMessage(from: source), expected)
        }
        XCTAssertEqual(AnthropicProvider.extractAPIErrorMessage(from: #"responseUnsuccessful(description: " status code 400oops")"#), " status code 400oops")
        XCTAssertEqual(AnthropicProvider.extractAPIErrorMessage(from: #"responseUnsuccessful(description: "status code nope")"#), "status code nope")
    }

    func testSDKUnicodeDigitsUseUTF16MatchBoundary() {
        XCTAssertEqual(AnthropicProvider.extractAPIErrorMessage(from: #"responseUnsuccessful(description: "status code 𝟜𝟘𝟘abcdef")"#), "[𝟜𝟘𝟘] abcdef")
    }

    func testInjectedReaderIsSkippedForTransportErrors() {
        let errors: [Error] = [CancellationError(), NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled),
                               NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut)]
        for error in errors {
            var reads = 0
            _ = AnthropicErrorPolicy.map(error) { reads += 1; return "unused" }
            XCTAssertEqual(reads, 0)
        }
    }

    func testInjectedReaderIsConsumedExactlyOnceForEveryOtherCategory() {
        let errors: [Error] = [DescribedError(description: "401"), DescribedError(description: "429"),
                              DescribedError(description: "500"), DescribedError(description: "ordinary"),
                              Senko.LLMError.cancelled, NSError(domain: "OtherDomain", code: NSURLErrorCancelled)]
        for error in errors {
            var reads = 0
            _ = AnthropicErrorPolicy.map(error) { reads += 1; return #"{"error":"captured"}"# }
            XCTAssertEqual(reads, 1, "\(error)")
        }
    }

    func testInjectedReaderRunsBeforeSDKDescriptionAsInOriginalAdapter() {
        struct ObservedError: Error, CustomStringConvertible {
            var describe: () -> String
            var description: String { describe() }
        }
        var reads = 0
        let error = ObservedError {
            XCTAssertEqual(reads, 1)
            return "401"
        }
        let result = AnthropicErrorPolicy.map(error) {
            reads += 1
            return #"{"error":{"type":"x","message":"body"}}"#
        }
        guard case Senko.LLMError.invalidAPIKey(let detail) = result else { return XCTFail("\(result)") }
        XCTAssertEqual(detail, "[x] body")
        XCTAssertEqual(reads, 1)
    }

    func testInjectedReaderCannotReclassifyOriginalError() {
        assertProvider(AnthropicErrorPolicy.map(DescribedError(description: "ordinary")) {
            #"{"error":{"type":"x","message":"authentication 401 429 503"}}"#
        }, "[x] authentication 401 429 503")
    }

    func testRepeatedSDKDescriptionsHaveStableResults() {
        for _ in 0..<100 {
            XCTAssertEqual(AnthropicProvider.extractAPIErrorMessage(from: #"responseUnsuccessful(description: "status code 529busy")"#), "[529] busy")
        }
    }
}
