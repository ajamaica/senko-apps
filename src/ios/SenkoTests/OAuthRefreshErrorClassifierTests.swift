import XCTest

@testable import Senko

final class OAuthRefreshErrorClassifierTests: XCTestCase {
    func testJSONInvalidGrant_isFatal() {
        FrozenAdmissionAuthContracts.verify(
            suite: "oauth", testClass: "OAuthRefreshErrorClassifierTests",
            method: "testJSONInvalidGrant_isFatal")
    }

    func test401_isFatal_evenWithUnknownBody() {
        FrozenAdmissionAuthContracts.verify(
            suite: "oauth", testClass: "OAuthRefreshErrorClassifierTests",
            method: "test401_isFatal_evenWithUnknownBody")
    }

    func testRefreshTokenReused_plainText_isFatal_forRotatingProviders() {
        FrozenAdmissionAuthContracts.verify(
            suite: "oauth", testClass: "OAuthRefreshErrorClassifierTests",
            method: "testRefreshTokenReused_plainText_isFatal_forRotatingProviders")
    }

    func testRefreshTokenReused_JSON_isFatal() {
        FrozenAdmissionAuthContracts.verify(
            suite: "oauth", testClass: "OAuthRefreshErrorClassifierTests",
            method: "testRefreshTokenReused_JSON_isFatal")
    }

    func test500WithBodyContaining400_isNotFatal() {
        FrozenAdmissionAuthContracts.verify(
            suite: "oauth", testClass: "OAuthRefreshErrorClassifierTests",
            method: "test500WithBodyContaining400_isNotFatal")
    }

    func test503WithByteCount401_isNotFatal() {
        FrozenAdmissionAuthContracts.verify(
            suite: "oauth", testClass: "OAuthRefreshErrorClassifierTests",
            method: "test503WithByteCount401_isNotFatal")
    }

    func testRefreshTokenExpiryFieldName_isNotFatal() {
        FrozenAdmissionAuthContracts.verify(
            suite: "oauth", testClass: "OAuthRefreshErrorClassifierTests",
            method: "testRefreshTokenExpiryFieldName_isNotFatal")
    }

    func testTransientJSONWith5xx_isNotFatal() {
        FrozenAdmissionAuthContracts.verify(
            suite: "oauth", testClass: "OAuthRefreshErrorClassifierTests",
            method: "testTransientJSONWith5xx_isNotFatal")
    }

    func testNoMarker_networkErrorMessage_isNotFatal() {
        FrozenAdmissionAuthContracts.verify(
            suite: "oauth", testClass: "OAuthRefreshErrorClassifierTests",
            method: "testNoMarker_networkErrorMessage_isNotFatal")
    }

    func testNonProviderError_isNotFatal() {
        FrozenAdmissionAuthContracts.verify(
            suite: "oauth", testClass: "OAuthRefreshErrorClassifierTests",
            method: "testNonProviderError_isNotFatal")
    }

    func testReuse_notFatal_forNonRotatingProvider() {
        FrozenAdmissionAuthContracts.verify(
            suite: "oauth", testClass: "OAuthRefreshErrorClassifierTests",
            method: "testReuse_notFatal_forNonRotatingProvider")
    }

    func testParseStatus() {
        FrozenAdmissionAuthContracts.verify(
            suite: "oauth", testClass: "OAuthRefreshErrorClassifierTests", method: "testParseStatus")
    }

    func testParseErrorCode() {
        FrozenAdmissionAuthContracts.verify(
            suite: "oauth", testClass: "OAuthRefreshErrorClassifierTests", method: "testParseErrorCode")
    }

    func testWholeTokenMatching() {
        FrozenAdmissionAuthContracts.verify(
            suite: "oauth", testClass: "OAuthRefreshErrorClassifierTests", method: "testWholeTokenMatching")
    }

    func testFrozenAdmissionAuthContracts() {
        FrozenAdmissionAuthContracts.verify(
            suite: "oauth", testClass: "OAuthRefreshErrorClassifierTests", method: nil)
    }
}
