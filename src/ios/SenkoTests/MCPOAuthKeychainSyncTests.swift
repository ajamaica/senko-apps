import Foundation
import Security
import XCTest
@testable import Senko

/// MCP sign-in secrets are device-only. An item an older build stored with
/// iCloud Keychain sync on is moved to a device-only item the next time it is
/// written (a token refresh, a new client secret), and reads find either form.
final class MCPOAuthKeychainSyncTests: XCTestCase {
    /// A keychain of generic passwords for one service, keyed by account and
    /// sync flag, with the matching rules the app's queries rely on.
    final class FakeKeychain: @unchecked Sendable {
        struct Item: Equatable { var data: Data; var accessible: String }
        struct Key: Hashable { let account: String; let synced: Bool }
        var items: [Key: Item] = [:]
        var addStatus = errSecSuccess
        /// Before first unlock every call is refused.
        var locked = false
        /// Only the device-only items are locked away; synced ones still read.
        var deviceOnlyLocked = false
        /// Reads do not see device-only items (one written after the read looked).
        var hideDeviceOnlyFromReads = false
        var calls: [String] = []

        private func refused(_ query: [String: Any]) -> Bool {
            if locked { return true }
            guard deviceOnlyLocked else { return false }
            let sync = query[kSecAttrSynchronizable as String]
            return (sync as? Bool) == false || (sync as? NSNumber)?.boolValue == false
        }

        private func keys(matching query: [String: Any]) -> [Key] {
            let account = query[kSecAttrAccount as String] as? String
            let sync = query[kSecAttrSynchronizable as String]
            return items.keys.filter { key in
                guard account == nil || key.account == account else { return false }
                if let sync = sync as? String, sync == kSecAttrSynchronizableAny as String { return true }
                if let flag = sync as? Bool { return key.synced == flag }
                if let number = sync as? NSNumber { return key.synced == number.boolValue }
                return !key.synced // No sync attribute: only items that do not sync.
            }.sorted { !$0.synced && $1.synced }
        }

        var operations: MCPKeychainOperations {
            MCPKeychainOperations(
                copy: { [unowned self] query, result in
                    calls.append("copy")
                    if refused(query) { return errSecInteractionNotAllowed }
                    guard let key = keys(matching: query).first(where: { !hideDeviceOnlyFromReads || $0.synced }), let item = items[key] else { return errSecItemNotFound }
                    result = item.data as NSData
                    return errSecSuccess
                },
                add: { [unowned self] item in
                    calls.append("add")
                    if refused(item) { return errSecInteractionNotAllowed }
                    guard addStatus == errSecSuccess else { return addStatus }
                    let synced = (item[kSecAttrSynchronizable as String] as? Bool) ?? false
                    let key = Key(account: item[kSecAttrAccount as String] as! String, synced: synced)
                    guard items[key] == nil else { return errSecDuplicateItem }
                    items[key] = Item(data: item[kSecValueData as String] as! Data,
                                      accessible: item[kSecAttrAccessible as String] as! String)
                    return errSecSuccess
                },
                update: { [unowned self] query, changes in
                    calls.append("update")
                    if refused(query) { return errSecInteractionNotAllowed }
                    let found = keys(matching: query)
                    guard !found.isEmpty else { return errSecItemNotFound }
                    for key in found {
                        if let data = changes[kSecValueData as String] as? Data { items[key]?.data = data }
                        if let accessible = changes[kSecAttrAccessible as String] as? String { items[key]?.accessible = accessible }
                    }
                    return errSecSuccess
                },
                delete: { [unowned self] query in
                    calls.append("delete")
                    if refused(query) { return errSecInteractionNotAllowed }
                    let found = keys(matching: query)
                    guard !found.isEmpty else { return errSecItemNotFound }
                    for key in found { items[key] = nil }
                    return errSecSuccess
                })
        }
    }

    private var fake = FakeKeychain()
    private let afterFirstUnlock = kSecAttrAccessibleAfterFirstUnlock as String
    /// What new and migrated items use: never restored to another device.
    private let thisDeviceOnly = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String

    override func setUp() {
        fake = FakeKeychain()
        MCPOAuthController.keychain = fake.operations
    }

    override func tearDown() {
        MCPOAuthController.keychain = .system
    }

    private func tokensJSON(_ token: String) throws -> Data {
        try JSONEncoder().encode(MCPOAuthController.StoredTokens(accessToken: token, refreshToken: "refresh-made-up", expiresAt: 5))
    }

    func testRefreshMovesASyncedTokenItemToADeviceOnlyItem() throws {
        fake.items[.init(account: "srv#tokens", synced: true)] = .init(data: try tokensJSON("old-token-abc"), accessible: afterFirstUnlock)
        XCTAssertEqual(MCPOAuthController.tokens(server: "srv")?.accessToken, "old-token-abc", "a synced item is still read")

        MCPOAuthController.restoreTokens(.init(accessToken: "new-token-abc", refreshToken: "refresh-made-up", expiresAt: 9), server: "srv")

        XCTAssertNil(fake.items[.init(account: "srv#tokens", synced: true)], "the synced copy is gone")
        let kept = try XCTUnwrap(fake.items[.init(account: "srv#tokens", synced: false)])
        XCTAssertEqual(kept.accessible, thisDeviceOnly, "same accessibility as a new item")
        XCTAssertEqual(try JSONDecoder().decode(MCPOAuthController.StoredTokens.self, from: kept.data).accessToken, "new-token-abc")
        XCTAssertEqual(MCPOAuthController.tokens(server: "srv")?.accessToken, "new-token-abc")
    }

    func testSavingAClientSecretMovesASyncedItem() {
        fake.items[.init(account: "srv#secret", synced: true)] = .init(data: Data("old-secret".utf8), accessible: afterFirstUnlock)
        XCTAssertEqual(MCPOAuthController.clientSecret(server: "srv"), "old-secret")
        MCPOAuthController.setClientSecret(" new-secret ", server: "srv")
        XCTAssertEqual(Array(fake.items.keys), [.init(account: "srv#secret", synced: false)])
        XCTAssertEqual(fake.items.values.first?.data, Data("new-secret".utf8))
        XCTAssertEqual(MCPOAuthController.clientSecret(server: "srv"), "new-secret")
    }

    func testAFailedWriteKeepsTheSyncedValue() {
        fake.items[.init(account: "srv#secret", synced: true)] = .init(data: Data("old-secret".utf8), accessible: afterFirstUnlock)
        fake.addStatus = errSecInteractionNotAllowed
        MCPOAuthController.setClientSecret("new-secret", server: "srv")
        XCTAssertEqual(fake.items[.init(account: "srv#secret", synced: true)]?.data, Data("old-secret".utf8),
                       "nothing is deleted before the device-only copy exists")
        XCTAssertFalse(fake.calls.contains("delete"))
    }

    func testAnExistingDeviceOnlyItemIsUpdatedInPlaceAndASyncedTwinRemoved() {
        fake.items[.init(account: "srv#secret", synced: false)] = .init(data: Data("device".utf8), accessible: afterFirstUnlock)
        fake.items[.init(account: "srv#secret", synced: true)] = .init(data: Data("synced".utf8), accessible: afterFirstUnlock)
        XCTAssertEqual(MCPOAuthController.clientSecret(server: "srv"), "device", "the device-only item is preferred")
        MCPOAuthController.setClientSecret("next", server: "srv")
        XCTAssertEqual(fake.items, [.init(account: "srv#secret", synced: false): .init(data: Data("next".utf8), accessible: thisDeviceOnly)])
        XCTAssertFalse(fake.calls.contains("add"), "updated, not re-added")
    }

    func testANewItemIsDeviceOnly() {
        MCPOAuthController.setClientSecret("fresh", server: "srv")
        XCTAssertEqual(fake.items, [.init(account: "srv#secret", synced: false): .init(data: Data("fresh".utf8), accessible: thisDeviceOnly)])
    }

    func testSignOutAndPurgeRemoveBothForms() {
        fake.items[.init(account: "srv#tokens", synced: true)] = .init(data: Data("{}".utf8), accessible: afterFirstUnlock)
        fake.items[.init(account: "srv#secret", synced: true)] = .init(data: Data("s".utf8), accessible: afterFirstUnlock)
        fake.items[.init(account: "srv#secret", synced: false)] = .init(data: Data("s".utf8), accessible: afterFirstUnlock)
        MCPOAuthController.purge(server: "srv")
        XCTAssertTrue(fake.items.isEmpty)
    }

    /// The real Keychain, when the simulator lets a unit test write a synced item.
    func testRealKeychainMigratesASyncedItem() throws {
        MCPOAuthController.keychain = .system
        let service = MCPOAuthController.keychainService
        let account = "char-sync-migrate#secret"
        CharKeychain.delete(service: service, account: account)
        defer { CharKeychain.delete(service: service, account: account) }
        let seeded: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                     kSecAttrAccount as String: account, kSecValueData as String: Data("old".utf8),
                                     kSecAttrSynchronizable as String: kCFBooleanTrue as Any,
                                     kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]
        let status = SecItemAdd(seeded as CFDictionary, nil)
        try XCTSkipUnless(status == errSecSuccess, "this simulator refuses a synced item (OSStatus \(status)); needs a device check")
        XCTAssertEqual(MCPOAuthController.clientSecret(server: "char-sync-migrate"), "old")
        MCPOAuthController.setClientSecret("new", server: "char-sync-migrate")
        XCTAssertNil(CharKeychain.data(service: service, account: account, synchronizable: true))
        XCTAssertEqual(CharKeychain.data(service: service, account: account, synchronizable: false), Data("new".utf8))
        XCTAssertEqual(CharKeychain.attributes(service: service, account: account)?[kSecAttrAccessible as String] as? String,
                       kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
    }

    // MARK: Migration on read, and a locked Keychain (I5)

    func testReadingASyncedItemMovesItToADeviceOnlyItem() {
        fake.items[.init(account: "srv#secret", synced: true)] = .init(data: Data("never-rewritten".utf8), accessible: afterFirstUnlock)
        XCTAssertEqual(MCPOAuthController.clientSecret(server: "srv"), "never-rewritten")
        XCTAssertEqual(fake.items, [.init(account: "srv#secret", synced: false): .init(data: Data("never-rewritten".utf8), accessible: thisDeviceOnly)])
    }

    func testALockedKeychainNeverDeletes() {
        fake.items[.init(account: "srv#secret", synced: true)] = .init(data: Data("kept".utf8), accessible: afterFirstUnlock)
        fake.locked = true
        XCTAssertNil(MCPOAuthController.clientSecret(server: "srv"))
        MCPOAuthController.setClientSecret("new", server: "srv")
        fake.locked = false
        fake.deviceOnlyLocked = true
        XCTAssertEqual(MCPOAuthController.clientSecret(server: "srv"), "kept", "the synced value still reads")
        MCPOAuthController.setClientSecret("new", server: "srv")
        XCTAssertEqual(fake.items[.init(account: "srv#secret", synced: true)]?.data, Data("kept".utf8))
        XCTAssertFalse(fake.calls.contains("delete"), "errSecInteractionNotAllowed never leads to a delete")
    }
}
