import XCTest

@testable import Senko

final class ClaudeOAuthRefreshRaceTests: XCTestCase {
    func testStaleInvalidGrant_afterRotation_keepsNewToken() throws {
        FrozenOAuthRotationContracts.verify(
            suite: "claude", testClass: "ClaudeOAuthRefreshRaceTests",
            method: "testStaleInvalidGrant_afterRotation_keepsNewToken")
    }

    func testGenuineInvalidGrant_stillClearsCredentials() {
        FrozenOAuthRotationContracts.verify(
            suite: "claude", testClass: "ClaudeOAuthRefreshRaceTests",
            method: "testGenuineInvalidGrant_stillClearsCredentials")
    }

    func testInvalidGrant_noStoredToken_clears() {
        FrozenOAuthRotationContracts.verify(
            suite: "claude", testClass: "ClaudeOAuthRefreshRaceTests",
            method: "testInvalidGrant_noStoredToken_clears")
    }

    func testTransientFailure_keepsValidToken_noDelete() throws {
        FrozenOAuthRotationContracts.verify(
            suite: "claude", testClass: "ClaudeOAuthRefreshRaceTests",
            method: "testTransientFailure_keepsValidToken_noDelete")
    }

    func testTransientFailure_expiredToken_throwsReauth() {
        FrozenOAuthRotationContracts.verify(
            suite: "claude", testClass: "ClaudeOAuthRefreshRaceTests",
            method: "testTransientFailure_expiredToken_throwsReauth")
    }

    func testTransientFailure_prefersConcurrentlyRotatedToken() throws {
        FrozenOAuthRotationContracts.verify(
            suite: "claude", testClass: "ClaudeOAuthRefreshRaceTests",
            method: "testTransientFailure_prefersConcurrentlyRotatedToken")
    }

    func testFrozenOAuthRotationContracts() {
        FrozenOAuthRotationContracts.verify(
            suite: "claude", testClass: "ClaudeOAuthRefreshRaceTests", method: nil)
    }
}
