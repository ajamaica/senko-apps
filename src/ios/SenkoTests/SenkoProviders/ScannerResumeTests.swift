import Foundation
import Security
import XCTest
@testable import Senko

/// Review, second pass: The JSON field scanner resumes at a closing quote. Stub URL protocol and made-up data only.
@MainActor
final class ScannerResumeTests: XCTestCase {
    override func tearDown() async throws {
        CharHTTPStub.deactivate()
    }

    private func text(_ error: Error?) -> String {
        switch error as? Senko.LLMError {
        case .providerError(let message)?, .transientError(let message)?, .invalidAPIKey(let message)?: return message
        default: return error?.localizedDescription ?? "nil"
        }
    }

    func testAFieldAfterAPlainStringIsStillMasked() {
        for input in [#"Bad value \"x\". Body: {"password": "hunter2hunter2"}"#,
                      #"note "first" "api_key": "k-made-up-123456""#,
                      #"'a' 'password': 'hunter2hunter2'"#] {
            let shown = SecretRedaction.errorText(input, cap: 500)
            XCTAssertFalse(shown.contains("hunter2"), shown)
            XCTAssertFalse(shown.contains("made-up-123456"), shown)
        }
    }
}
