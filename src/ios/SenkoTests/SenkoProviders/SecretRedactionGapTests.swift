import Foundation
import XCTest
@testable import Senko

/// Shapes the first masking pass missed, and words it masked that hold no secret.
/// A secret in an address path (`/key/<value>/`) is a known limit: paths are shown.
final class SecretRedactionGapTests: XCTestCase {
    func testKeyPrefixAfterAnEncodedEquals() {
        XCTAssertEqual(SecretRedaction.errorText("redirect=%3DAIzaMadeUpMadeUp1234", cap: 500), "redirect=%3DAIza•••")
    }

    func testSignatureInsideAJSONEscapedAddress() {
        let shown = SecretRedaction.errorText(#"{"url":"https:\/\/cdn.example\/a.png?sig=made-up-sig&se=2030"}"#, cap: 500)
        XCTAssertFalse(shown.contains("made-up-sig"), shown)
        XCTAssertFalse(shown.contains("2030"), shown)
        XCTAssertTrue(shown.contains(#"cdn.example\/a.png?sig=•••&se=•••"#), shown)
    }

    func testASecretNamedFieldHoldingAnObjectOrArrayIsMaskedWhole() {
        XCTAssertEqual(SecretRedaction.errorText(#"{"credentials":{"user":"u","pass":"p"},"ok":1}"#, cap: 500),
                       #"{"credentials":•••,"ok":1}"#)
        XCTAssertEqual(SecretRedaction.errorText(#"{"api_keys":["k1","k2"],"n":2}"#, cap: 500), #"{"api_keys":•••,"n":2}"#)
    }

    func testShortBearerAndTokenValues() {
        XCTAssertEqual(SecretRedaction.errorText("Bearer abc", cap: 500), "Bearer •••")
        XCTAssertEqual(SecretRedaction.errorText("Authorization: Token abc", cap: 500), "Authorization: •••")
    }

    func testOrdinaryWordsEndingInKeyAreLeftAlone() {
        XCTAssertEqual(SecretRedaction.errorText("monkey=banana turnkey: yes {\"hockey\":\"team\"}", cap: 500),
                       "monkey=banana turnkey: yes {\"hockey\":\"team\"}")
        XCTAssertEqual(SecretRedaction.errorText("apikey=made-up client_secret=made-up authToken: made-up", cap: 500),
                       "apikey=••• client_secret=••• authToken: •••")
    }

    func testJSONEscapedFieldsInsideAString() {
        XCTAssertEqual(SecretRedaction.errorText(#"{"detail":"{\"access_token\":\"made-up\",\"n\":1}"}"#, cap: 500),
                       #"{"detail":"{\"access_token\":\"•••\",\"n\":1}"}"#)
    }
}
