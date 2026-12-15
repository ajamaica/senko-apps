import XCTest

@testable import Senko

final class KimiOAuthTests: XCTestCase {
    func testStaleInvalidGrant_afterRotation_keepsNewToken() throws {
        FrozenOAuthRotationContracts.verify(
            suite: "kimi", testClass: "KimiOAuthTests",
            method: "testStaleInvalidGrant_afterRotation_keepsNewToken")
    }

    func testInvalidGrant_noRotation_deletesCredentials() {
        FrozenOAuthRotationContracts.verify(
            suite: "kimi", testClass: "KimiOAuthTests",
            method: "testInvalidGrant_noRotation_deletesCredentials")
    }

    func testTransientFailure_keepsExistingValidToken() throws {
        FrozenOAuthRotationContracts.verify(
            suite: "kimi", testClass: "KimiOAuthTests", method: "testTransientFailure_keepsExistingValidToken"
        )
    }

    func testTransientFailure_butExpired_throws() {
        FrozenOAuthRotationContracts.verify(
            suite: "kimi", testClass: "KimiOAuthTests", method: "testTransientFailure_butExpired_throws")
    }

    func testPoll_success() {
        FrozenOAuthRotationContracts.verify(
            suite: "kimi", testClass: "KimiOAuthTests", method: "testPoll_success")
    }

    func testPoll_pending() {
        FrozenOAuthRotationContracts.verify(
            suite: "kimi", testClass: "KimiOAuthTests", method: "testPoll_pending")
    }

    func testPoll_slowDown_bumpsInterval() {
        FrozenOAuthRotationContracts.verify(
            suite: "kimi", testClass: "KimiOAuthTests", method: "testPoll_slowDown_bumpsInterval")
    }

    func testPoll_denied() {
        FrozenOAuthRotationContracts.verify(
            suite: "kimi", testClass: "KimiOAuthTests", method: "testPoll_denied")
    }

    func testPoll_expired() {
        FrozenOAuthRotationContracts.verify(
            suite: "kimi", testClass: "KimiOAuthTests", method: "testPoll_expired")
    }

    func testPoll_unknownErrorIsFatal() {
        FrozenOAuthRotationContracts.verify(
            suite: "kimi", testClass: "KimiOAuthTests", method: "testPoll_unknownErrorIsFatal")
    }

    func testParseDeviceAuthorization_prefersCompleteURL() throws {
        FrozenOAuthRotationContracts.verify(
            suite: "kimi", testClass: "KimiOAuthTests",
            method: "testParseDeviceAuthorization_prefersCompleteURL")
    }

    func testParseDeviceAuthorization_missingFieldsThrows() {
        FrozenOAuthRotationContracts.verify(
            suite: "kimi", testClass: "KimiOAuthTests",
            method: "testParseDeviceAuthorization_missingFieldsThrows")
    }

    func testFrozenOAuthRotationContracts() {
        FrozenOAuthRotationContracts.verify(suite: "kimi", testClass: "KimiOAuthTests", method: nil)
    }
}
