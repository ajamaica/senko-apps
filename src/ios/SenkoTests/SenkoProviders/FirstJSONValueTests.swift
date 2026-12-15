import Foundation
import Security
import XCTest
@testable import Senko

/// Review, second pass: The first complete JSON value, whatever comes first. Stub URL protocol and made-up data only.
@MainActor
final class FirstJSONValueTests: XCTestCase {
    override func tearDown() async throws {
        CharHTTPStub.deactivate()
    }

    private func text(_ error: Error?) -> String {
        switch error as? Senko.LLMError {
        case .providerError(let message)?, .transientError(let message)?, .invalidAPIKey(let message)?: return message
        default: return error?.localizedDescription ?? "nil"
        }
    }

    func testTheFirstJSONValueIsFoundAfterManyFalseStarts() {
        let body = "{a} {b} [c] {d} {e} " + #"{"error":{"code":400,"message":"Found it."}}"#
        XCTAssertEqual(ProviderErrorText.message(fromBody: body, shape: .google), "Found it.")
    }
}
