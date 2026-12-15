import Foundation
import XCTest
@testable import Senko

/// The iOS form of the redaction rules Android applies (`util/SecretRedaction.kt`).
final class SecretRedactionTests: XCTestCase {
    func testAddressRules() {
        XCTAssertEqual(SecretRedaction.address("https://user:pw@host.example:8443/a/b?x=1&flag&longbareparameter1#frag"),
                       "https://•••@host.example:8443/a/b?x=•••&flag&•••#•••")
        XCTAssertEqual(SecretRedaction.address("https://host.example/path"), "https://host.example/path")
        XCTAssertEqual(SecretRedaction.inText("see (https://h.example/?token=t1)."), "see (https://h.example/?token=•••).")
    }

    func testCredentialRules() {
        let masked = SecretRedaction.errorText(#"x Bearer abcdefghijkl {"api_key":"k-123456","max_tokens":4096,"access_token":"tok"} password=hunter2 sk-madeupmadeupmadeup"#, cap: 500)
        XCTAssertEqual(masked, #"x Bearer ••• {"api_key":"•••","max_tokens":4096,"access_token":"•••"} password=••• sk-•••"#)
        XCTAssertEqual(SecretRedaction.errorText("Authorization: Bearer abcdefghijkl\nnext", cap: 500), "Authorization: •••\nnext")
        XCTAssertEqual(SecretRedaction.errorText("plain words", cap: 5), "plain")
    }

    func testLogSummaryNamesNoText() {
        let summary = SecretRedaction.logSummary(Senko.LLMError.providerError(message: "[400] my private prompt"))
        XCTAssertEqual(summary, "kind=providerError status=400 length=\("Provider error: [400] my private prompt".count)")
    }
}
