import Foundation
import Security
import XCTest
@testable import Senko

final class ProviderKeychainStorageTests: XCTestCase {
    final class FakeKeychain {
        struct Reply {
            let status: OSStatus
            let value: AnyObject?
            var writesResult = true
        }
        var replies: [Reply] = []
        var calls: [(String, [String: Any])] = []
        var readInputs: [AnyObject?] = []
        var notifications: [String] = []
        var addStatus = errSecSuccess
        var deleteStatus = errSecSuccess
        var operations: ProviderKeychainOperations {
            ProviderKeychainOperations(read: { [unowned self] query, result in
                calls.append(("read", query)); readInputs.append(result)
                guard !replies.isEmpty else { XCTFail("Unexpected Keychain read"); return errSecItemNotFound }
                let reply = replies.removeFirst()
                if reply.writesResult { result = reply.value }
                return reply.status
            }, add: { [unowned self] query in calls.append(("add", query)); return addStatus },
               delete: { [unowned self] query in calls.append(("delete", query)); return deleteStatus })
        }
    }
    struct Token: Codable, Equatable { let value: String; let expires: Int }
    struct Unencodable: Codable {
        init() {}
        init(from decoder: Decoder) throws {}
        func encode(to encoder: Encoder) throws { throw NSError(domain: "synthetic", code: 1) }
    }
    private var suites: [String] = []
    private let fixedDate = Date(timeIntervalSince1970: 12345)
    private func rig() -> (ProviderKeychainStorage, FakeKeychain, UserDefaults) {
        let suite = "senko.keychain.tests." + UUID().uuidString
        suites.append(suite)
        let defaults = UserDefaults(suiteName: suite)!
        let fake = FakeKeychain()
        return (ProviderKeychainStorage(operations: fake.operations, defaults: defaults, now: { self.fixedDate },
            notifyAuthChanged: { fake.notifications.append($0) }), fake, defaults)
    }
    override func tearDown() {
        for suite in suites { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        suites.removeAll(); super.tearDown()
    }
    private func base(_ id: String = "p", account: String = "api-key") -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.usesenko.app.provider."+id,
         kSecAttrAccount as String: account]
    }
    private func assertQuery(_ actual: [String: Any], _ expected: [String: Any], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(NSDictionary(dictionary: actual).isEqual(to: expected), "Unexpected Keychain attributes", file: file, line: line)
    }

    func testAPIWriteDeletesBothFormsThenAddsSyncAndStampsEvenOnFailure() {
        let (store, fake, defaults) = rig()
        fake.addStatus = errSecAuthFailed; fake.deleteStatus = errSecInteractionNotAllowed
        store.saveAPIKey("synthetic 🔑", instanceId: "p")
        XCTAssertEqual(fake.calls.map(\.0), ["delete", "delete", "add"])
        let legacy = base(); var sync = legacy; sync[kSecAttrSynchronizable as String] = true
        var add = sync; add[kSecValueData as String] = Data("synthetic 🔑".utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        assertQuery(fake.calls[0].1, legacy); assertQuery(fake.calls[1].1, sync); assertQuery(fake.calls[2].1, add)
        XCTAssertEqual(defaults.object(forKey: "providerKey.savedAt.p") as? Date, fixedDate)
        XCTAssertEqual(store.apiKeySavedAt(instanceId: "p"), fixedDate)
        XCTAssertEqual(fake.notifications, ["p"])
    }

    func testStringSaveKeepsExplicitAccountAndDoesNotStampAPIDate() {
        for value in ["", "synthetic-é\u{0}🔑"] {
            let (store, fake, defaults) = rig()
            store.saveOAuthString(value, instanceId: "p/é\u{0}", account: "api-key")
            XCTAssertEqual(fake.calls.map(\.0), ["delete", "delete", "add"])
            assertQuery(fake.calls[0].1, base("p/é\u{0}"))
            XCTAssertEqual(fake.calls[2].1[kSecValueData as String] as? Data, Data(value.utf8))
            XCTAssertNil(defaults.object(forKey: "providerKey.savedAt.p/é\u{0}"))
            XCTAssertEqual(fake.notifications, ["p/é\u{0}"])
        }
    }

    func testTypedTokenEncodeFailureHasNoSideEffectsAndSuccessSharesOAuthAccount() throws {
        let (store, fake, _) = rig()
        store.saveOAuthToken(Unencodable(), instanceId: "p")
        XCTAssertTrue(fake.calls.isEmpty); XCTAssertTrue(fake.notifications.isEmpty)
        let token = Token(value: "synthetic", expires: 4)
        store.saveOAuthToken(token, instanceId: "p")
        XCTAssertEqual(fake.calls.map(\.0), ["delete", "delete", "add"])
        assertQuery(fake.calls[0].1, base(account: "oauth-token"))
        let data = try XCTUnwrap(fake.calls[2].1[kSecValueData as String] as? Data)
        XCTAssertEqual(try JSONDecoder().decode(Token.self, from: data), token)
        XCTAssertEqual(fake.notifications, ["p"])
    }

    func testRawOAuthPreservesOpaqueBytesUsesAnyQueryAndDoesNotNotifyOrStamp() {
        let (store, fake, defaults) = rig()
        let bytes = Data([0, 255, 128, 7])
        fake.addStatus = errSecAuthFailed
        store.saveRawOAuthToken(bytes, instanceId: "p")
        XCTAssertEqual(fake.calls[2].1[kSecValueData as String] as? Data, bytes)
        XCTAssertTrue(fake.notifications.isEmpty)
        XCTAssertNil(defaults.object(forKey: "providerKey.savedAt.p"))
        fake.replies = [.init(status: errSecSuccess, value: bytes as NSData)]
        XCTAssertEqual(store.loadRawOAuthToken(instanceId: "p"), bytes)
        var query = base(account: "oauth-token")
        query[kSecReturnData as String] = true; query[kSecMatchLimit as String] = kSecMatchLimitOne
        query[kSecAttrSynchronizable as String] = kSecAttrSynchronizableAny
        assertQuery(fake.calls[3].1, query)
        XCTAssertEqual(fake.calls.map(\.0), ["delete", "delete", "add", "read"])
    }

    func testSyncDataStopsStringFallbackEvenWhenUTF8IsInvalidOrEmpty() {
        for bytes in [Data([255]), Data()] {
            let (store, fake, _) = rig()
            fake.replies = [.init(status: errSecSuccess, value: bytes as NSData)]
            XCTAssertEqual(store.loadAPIKey(instanceId: "p"), String(data: bytes, encoding: .utf8))
            XCTAssertEqual(fake.calls.count, 1)
            XCTAssertEqual(fake.calls[0].1[kSecAttrSynchronizable as String] as? Bool, true)
        }
    }

    func testReadFallbackOccursOnStatusOrResultTypeFailureAndOmitsLegacySyncAttribute() {
        for reply in [FakeKeychain.Reply(status: errSecItemNotFound, value: nil), .init(status: errSecSuccess, value: "not data" as NSString)] {
            let (store, fake, _) = rig()
            fake.replies = [reply, .init(status: errSecSuccess, value: Data("legacy".utf8) as NSData)]
            XCTAssertEqual(store.loadOAuthString(instanceId: "p", account: "manual-oauth-token"), "legacy")
            XCTAssertEqual(fake.calls.map(\.0), ["read", "read"])
            var query = base(account: "manual-oauth-token")
            query[kSecReturnData as String] = true; query[kSecMatchLimit as String] = kSecMatchLimitOne
            var sync = query; sync[kSecAttrSynchronizable as String] = true
            assertQuery(fake.calls[0].1, sync); assertQuery(fake.calls[1].1, query)
            XCTAssertTrue(fake.notifications.isEmpty)
        }
    }

    func testTypedDecodeFailureStopsFallbackButLegacyDecodedValueCanBeUsed() throws {
        let (store, fake, _) = rig()
        fake.replies = [.init(status: errSecSuccess, value: Data("invalid-json".utf8) as NSData)]
        XCTAssertNil(store.loadOAuthToken(instanceId: "p", as: Token.self))
        XCTAssertEqual(fake.calls.count, 1)
        let token = Token(value: "synthetic", expires: 9)
        fake.replies = [.init(status: errSecAuthFailed, value: nil), .init(status: errSecSuccess, value: try JSONEncoder().encode(token) as NSData)]
        XCTAssertEqual(store.loadOAuthToken(instanceId: "p", as: Token.self), token)
        XCTAssertEqual(fake.calls.count, 3)
    }

    func testFallbackRetainsExistingOutputSlotPolicyForEachCredentialKind() throws {
        let (store, fake, _) = rig()
        let bytes = Data("synthetic".utf8)
        func replies(_ bytes: Data) -> [FakeKeychain.Reply] {
            [.init(status: errSecItemNotFound, value: bytes as NSData), .init(status: errSecSuccess, value: nil, writesResult: false)]
        }
        fake.replies = replies(bytes)
        XCTAssertNil(store.loadAPIKey(instanceId: "p"))
        XCTAssertNil(fake.readInputs[1])
        fake.replies = replies(bytes)
        XCTAssertEqual(store.loadOAuthString(instanceId: "p", account: "manual"), "synthetic")
        XCTAssertEqual(fake.readInputs[3] as? Data, bytes)
        let token = Token(value: "synthetic", expires: 2)
        fake.replies = replies(try JSONEncoder().encode(token))
        XCTAssertEqual(store.loadOAuthToken(instanceId: "p", as: Token.self), token)
    }

    func testDeletesBothFormsAndNotifiesEvenOnFailureOnlyAPIClearsStamp() {
        let (store, fake, _) = rig()
        store.stampAPIKeySavedAt(fixedDate, instanceId: "p")
        fake.deleteStatus = errSecAuthFailed
        store.deleteOAuthString(instanceId: "p", account: "api-key")
        XCTAssertEqual(store.apiKeySavedAt(instanceId: "p"), fixedDate)
        store.deleteOAuthToken(instanceId: "p")
        XCTAssertEqual(store.apiKeySavedAt(instanceId: "p"), fixedDate)
        store.deleteAPIKey(instanceId: "p")
        XCTAssertEqual(store.apiKeySavedAt(instanceId: "p"), .distantPast)
        XCTAssertEqual(fake.notifications, ["p", "p", "p"])
        XCTAssertEqual(fake.calls.map(\.0), Array(repeating: "delete", count: 6))
        for index in stride(from: 0, to: 6, by: 2) {
            XCTAssertNil(fake.calls[index].1[kSecAttrSynchronizable as String])
            XCTAssertEqual(fake.calls[index+1].1[kSecAttrSynchronizable as String] as? Bool, true)
        }
    }

    func testStampAccessorsAndRawReadFailureDoNotNotifyOrPerformExtraReads() {
        let (store, fake, defaults) = rig()
        XCTAssertEqual(store.apiKeySavedAt(instanceId: "p"), .distantPast)
        defaults.set("invalid", forKey: "providerKey.savedAt.p")
        XCTAssertEqual(store.apiKeySavedAt(instanceId: "p"), .distantPast)
        store.stampAPIKeySavedAt(fixedDate, instanceId: "p")
        XCTAssertEqual(store.apiKeySavedAt(instanceId: "p"), fixedDate)
        XCTAssertTrue(fake.calls.isEmpty)
        for reply in [FakeKeychain.Reply(status: errSecAuthFailed, value: Data([0]) as NSData), .init(status: errSecSuccess, value: "bad" as NSString)] {
            fake.replies = [reply]
            XCTAssertNil(store.loadRawOAuthToken(instanceId: "p"))
        }
        XCTAssertEqual(fake.calls.count, 2); XCTAssertTrue(fake.notifications.isEmpty)
    }
}
