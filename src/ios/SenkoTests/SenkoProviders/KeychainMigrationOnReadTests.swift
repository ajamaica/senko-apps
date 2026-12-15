import Foundation
import Security
import XCTest
@testable import Senko

/// Review, second pass: Migration on read never overwrites a device-only item. Stub URL protocol and made-up data only.
@MainActor
final class KeychainMigrationOnReadTests: XCTestCase {
    override func tearDown() async throws {
        CharHTTPStub.deactivate()
        MCPOAuthController.keychain = .system
    }

    private func text(_ error: Error?) -> String {
        switch error as? Senko.LLMError {
        case .providerError(let message)?, .transientError(let message)?, .invalidAPIKey(let message)?: return message
        default: return error?.localizedDescription ?? "nil"
        }
    }

    func testMigrationOnReadIsAddOnly() {
        let fake = MCPOAuthKeychainSyncTests.FakeKeychain()
        fake.items[.init(account: "srv#secret", synced: false)] = .init(data: Data("newer".utf8),
            accessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
        fake.items[.init(account: "srv#secret", synced: true)] = .init(data: Data("older".utf8),
            accessible: kSecAttrAccessibleAfterFirstUnlock as String)
        fake.hideDeviceOnlyFromReads = true // as if the device-only item appeared after the read looked
        MCPOAuthController.keychain = fake.operations
        _ = MCPOAuthController.clientSecret(server: "srv")
        XCTAssertEqual(fake.items[.init(account: "srv#secret", synced: false)]?.data, Data("newer".utf8))
        XCTAssertFalse(fake.calls.contains("update"), "migration on read only adds")
        XCTAssertNil(fake.items[.init(account: "srv#secret", synced: true)], "a duplicate counts as done")
    }
}
