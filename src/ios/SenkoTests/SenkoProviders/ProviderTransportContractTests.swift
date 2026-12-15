import Foundation
import XCTest
@testable import Senko

final class ProviderTransportContractTests: XCTestCase {
    func testURLJoiningAgainstRecordedFixtures() {
        // Original fixtures, with explicit corrections for malformed query/path joins.
        let cases: [[String]] = [
            ["https://relay/api?token=t#keep", "models", "my model:generateContent", "https://relay/api/models/my%20model:generateContent?token=t#keep"],
            ["https://h", "v1", "models", "https://h/v1/models"],
            [" https://h/api/ ", "/v1/", "/models/", "https://h/api/v1/models"],
            ["", "v1", "models", "v1/models"],
            ["", "/v1", "models", "/v1/models"],
            ["https://h/base?key=old#original", "v1", "models?a=b c&k=v#new section", "https://h/base/v1/models?key=old&a=b%20c&k=v#new%20section"],
            ["https://h", "", "models?a=b%20c&k=v%2Bq#x%20y", "https://h/models?a=b%20c&k=v%2Bq#x%20y"],
            ["https://h", "", "models?a=100%&k=x+y#100%", "https://h/models?a=100%25&k=x%2By#100%25"],
            ["https://h", "", "models?key=a=b&empty=&bare", "https://h/models?key=a=b&empty=&bare"],
            ["https://h/a", "", "models:generateContent", "https://h/a/models:generateContent"],
            ["https://[invalid", "v1", "models?q=x y#z", "https://[invalid/v1/models?q=x y#z"],
            ["https://h/?base=hello%20world", "", "models?next=x+y", "https://h/models?base=hello%20world&next=x+y"],
            ["https://h/path#old", "", "models", "https://h/path/models#old"],
            ["https://h", "", "", "https://h"],
            ["https://h/a%20b", "v1", "c%20d", "https://h/a%20b/v1/c%2520d"],
            ["relative/base?x=1", "/v1/", "models?q=100%", "relative/base/v1/models?x=1&q=100%25"],
            ["https://h?x=1", "v1", "models?q=100%", "https://h/v1/models?x=1&q=100%25"],
            ["https://h/a", "", "models?q=a+b c", "https://h/a/models?q=a%2Bb%20c"],
            ["https://h", "v1?not-last=1", "models", "https://h/v1%3Fnot-last=1/models"],
            ["https://h", " /v1/ ", " models ", "https://h/%20/v1/%20/%20models%20"],

        ]
        for row in cases { XCTAssertEqual(URLBuilding.join(row[0], row[1], row[2]), row[3], "Input: \(row.prefix(3))") }
    }

    func testErrorRoutingAndFallbackLabels() {
        let rows: [(LLMError, Bool, Bool, String)] = [
            (.invalidAPIKey(detail: ""), false, true, "Invalid API key"),
            (.networkError(underlying: URLError(.timedOut)), true, false, "Error"),
            (.providerError(message: "bad request"), false, true, "Provider error: bad request"),
            (.transientError(message: "try later"), true, false, "Error"),
            (.decodingError(underlying: URLError(.cannotDecodeRawData)), false, false, "Error"),
            (.rateLimited, false, true, "Rate limited"),
            (.cancelled, false, false, "Error"),
            (.unknown(underlying: nil), false, false, "Error")
        ]
        for (error, retry, fallback, reason) in rows {
            XCTAssertEqual(error.isRetryable, retry)
            XCTAssertEqual(error.isFallbackable, fallback)
            XCTAssertEqual(error.fallbackReason, reason)
        }
        XCTAssertEqual(LLMError.providerError(message: String(repeating: "界", count: 80)).fallbackReason,
                       "Provider error: " + String(repeating: "界", count: 60))
    }

    /// The gateway's signal and a direct provider's own wording both ask for
    /// a compaction: neither is retried as it is nor moved to another model.
    func testContextRejectionsAskForCompactionFromGatewayAndProviders() {
        for message in ["[400] context_too_large", "Compact this conversation to continue in the same chat.",
                        "context_length_exceeded", "[400] Prompt is too long: 210000 tokens > 200000 maximum"] {
            let error = LLMError.providerError(message: message)
            XCTAssertTrue(error.isContextTooLarge, message)
            XCTAssertFalse(error.isRetryable, message)
            XCTAssertFalse(error.isFallbackable, message)
        }
        XCTAssertTrue(LLMError.providerError(message: "model_not_found").isFallbackable)
        XCTAssertFalse(LLMError.transientError(message: "context_too_large").isContextTooLarge)
    }
}
