import XCTest

@testable import Senko

final class OAuthRefreshRaceAllProvidersTests: XCTestCase {
    func testStaleRotationError_keepsNewToken_allProviders() throws {
        FrozenOAuthRotationContracts.verify(
            suite: "all", testClass: "OAuthRefreshRaceAllProvidersTests",
            method: "testStaleRotationError_keepsNewToken_allProviders")
    }

    func testGenuineInvalid_clearsCredentials_allProviders() {
        FrozenOAuthRotationContracts.verify(
            suite: "all", testClass: "OAuthRefreshRaceAllProvidersTests",
            method: "testGenuineInvalid_clearsCredentials_allProviders")
    }

    func testTransientFailure_keepsValidToken_allProviders() throws {
        FrozenOAuthRotationContracts.verify(
            suite: "all", testClass: "OAuthRefreshRaceAllProvidersTests",
            method: "testTransientFailure_keepsValidToken_allProviders")
    }

    func testTransientFailure_expiredToken_throws_allProviders() {
        FrozenOAuthRotationContracts.verify(
            suite: "all", testClass: "OAuthRefreshRaceAllProvidersTests",
            method: "testTransientFailure_expiredToken_throws_allProviders")
    }

    func testRotationSignalClassification() {
        FrozenOAuthRotationContracts.verify(
            suite: "all", testClass: "OAuthRefreshRaceAllProvidersTests",
            method: "testRotationSignalClassification")
    }

    func testFrozenOAuthRotationContracts() {
        FrozenOAuthRotationContracts.verify(
            suite: "all", testClass: "OAuthRefreshRaceAllProvidersTests", method: nil)
    }
}
