import Foundation
import Security

/// Security operations are injectable so storage policy can be checked without
/// reading or changing the device's Keychain.
struct ProviderKeychainOperations {
    var read: ([String: Any], inout AnyObject?) -> OSStatus
    var add: ([String: Any]) -> OSStatus
    var delete: ([String: Any]) -> OSStatus

    static let system = Self(
        read: { query, result in SecItemCopyMatching(query as CFDictionary, &result) },
        add: { SecItemAdd($0 as CFDictionary, nil) },
        delete: { SecItemDelete($0 as CFDictionary) }
    )
}

// MARK: - Storage policy

/// Per-provider credential persistence. Transport, timestamps and notifications
/// have separate owners; every public operation keeps its existing failure policy.
struct ProviderKeychainStorage {
    private struct Item {
        let instanceId: String
        let account: String
        var query: [String: Any] {
            [kSecClass as String: kSecClassGenericPassword,
             kSecAttrService as String: "com.usesenko.app.provider.\(instanceId)",
             kSecAttrAccount as String: account]
        }
        var readQuery: [String: Any] {
            var value = query
            value[kSecReturnData as String] = true
            value[kSecMatchLimit as String] = kSecMatchLimitOne
            return value
        }
        var context: String { "instanceId=\(instanceId.prefix(8)) acct=\(account)" }
    }
    private struct Read {
        let data: Data?
        let source: String
        let status: OSStatus
        let syncStatus: OSStatus
        var diagnostic: String { "src=\(source) status=\(status) syncStatus=\(syncStatus)" }
    }
    private let operations: ProviderKeychainOperations
    private let defaults: UserDefaults
    private let now: () -> Date
    private let notifyAuthChanged: (String) -> Void
    private let logger = AppLogger(category: "Keychain")

    init(operations: ProviderKeychainOperations = .system, defaults: UserDefaults = .standard,
         now: @escaping () -> Date = Date.init, notifyAuthChanged: @escaping (String) -> Void) {
        self.operations = operations
        self.defaults = defaults
        self.now = now
        self.notifyAuthChanged = notifyAuthChanged
    }

    private func stampKey(_ instanceId: String) -> String { "providerKey.savedAt.\(instanceId)" }
    func apiKeySavedAt(instanceId: String) -> Date {
        defaults.object(forKey: stampKey(instanceId)) as? Date ?? .distantPast
    }
    func stampAPIKeySavedAt(_ date: Date, instanceId: String) {
        defaults.set(date, forKey: stampKey(instanceId))
    }

    func saveAPIKey(_ key: String, instanceId: String, caller: String = #function) {
        let item = Item(instanceId: instanceId, account: "api-key")
        let status = replace(Data(key.utf8), item: item)
        // Existing LWW semantics stamp attempted saves, including failed adds.
        stampAPIKeySavedAt(now(), instanceId: instanceId)
        logger.info("write apiKey \(item.context) keyLen=\(key.count) addStatus=\(status) caller=\(caller)")
        notifyAuthChanged(instanceId)
    }
    func loadAPIKey(instanceId: String, caller: String = #function) -> String? {
        loadString(Item(instanceId: instanceId, account: "api-key"), kind: "apiKey", resetLegacyOutput: true, caller: caller)
    }
    func deleteAPIKey(instanceId: String, caller: String = #function) {
        let item = Item(instanceId: instanceId, account: "api-key")
        let status = remove(item)
        defaults.removeObject(forKey: stampKey(instanceId))
        reportDelete(item, kind: "apiKey", status: status, caller: caller)
    }

    // Raw backup blobs share the typed OAuth item, but retain their distinct
    // single-query read policy and do not stamp or notify on writes.
    func saveRawOAuthToken(_ data: Data, instanceId: String) {
        let status = replace(data, item: Item(instanceId: instanceId, account: "oauth-token"))
        if status != errSecSuccess {
            logger.warning("write rawOAuthToken instanceId=\(instanceId.prefix(8)) status=\(status)")
        }
    }
    func loadRawOAuthToken(instanceId: String) -> Data? {
        var query = Item(instanceId: instanceId, account: "oauth-token").readQuery
        query[kSecAttrSynchronizable as String] = kSecAttrSynchronizableAny
        var result: AnyObject?
        guard operations.read(query, &result) == errSecSuccess else { return nil }
        return result as? Data
    }
    func saveOAuthToken<T: Codable>(_ token: T, instanceId: String, caller: String = #function) {
        guard let data = try? JSONEncoder().encode(token) else {
            logger.warning("write oauthToken instanceId=\(instanceId.prefix(8)) ENCODE FAILED caller=\(caller)")
            return
        }
        let item = Item(instanceId: instanceId, account: "oauth-token")
        let status = replace(data, item: item)
        logger.info("write oauthToken \(item.context) blobLen=\(data.count) addStatus=\(status) caller=\(caller)")
        notifyAuthChanged(instanceId)
    }
    func loadOAuthToken<T: Codable>(instanceId: String, as type: T.Type, caller: String = #function) -> T? {
        let item = Item(instanceId: instanceId, account: "oauth-token")
        let read = syncFirst(item, resetLegacyOutput: false)
        let decoded = read.data.flatMap { try? JSONDecoder().decode(type, from: $0) }
        logger.info("read oauthToken \(item.context) \(read.diagnostic) hit=\(read.data != nil) decoded=\(decoded != nil) caller=\(caller)")
        return decoded
    }
    func deleteOAuthToken(instanceId: String, caller: String = #function) {
        let item = Item(instanceId: instanceId, account: "oauth-token")
        reportDelete(item, kind: "oauthToken", status: remove(item), caller: caller)
    }
    func saveOAuthString(_ value: String, instanceId: String, account: String, caller: String = #function) {
        let item = Item(instanceId: instanceId, account: account)
        let status = replace(Data(value.utf8), item: item)
        logger.info("write oauthString \(item.context) valLen=\(value.count) addStatus=\(status) caller=\(caller)")
        notifyAuthChanged(instanceId)
    }
    func loadOAuthString(instanceId: String, account: String, caller: String = #function) -> String? {
        loadString(Item(instanceId: instanceId, account: account), kind: "oauthString", resetLegacyOutput: false, caller: caller)
    }
    func deleteOAuthString(instanceId: String, account: String, caller: String = #function) {
        let item = Item(instanceId: instanceId, account: account)
        reportDelete(item, kind: "oauthString", status: remove(item), caller: caller)
    }

    private func replace(_ data: Data, item: Item) -> OSStatus {
        _ = remove(item)
        var query = item.query
        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        query[kSecAttrSynchronizable as String] = true
        return operations.add(query)
    }
    private func remove(_ item: Item) -> (legacy: OSStatus, sync: OSStatus) {
        var query = item.query
        let legacy = operations.delete(query)
        query[kSecAttrSynchronizable as String] = true
        return (legacy, operations.delete(query))
    }
    private func syncFirst(_ item: Item, resetLegacyOutput: Bool) -> Read {
        var query = item.readQuery
        query[kSecAttrSynchronizable as String] = true
        var result: AnyObject?
        let sync = operations.read(query, &result)
        if sync == errSecSuccess, let data = result as? Data {
            return Read(data: data, source: "sync", status: sync, syncStatus: sync)
        }
        query.removeValue(forKey: kSecAttrSynchronizable as String)
        // API-key reads previously cleared the output slot before fallback;
        // typed OAuth and OAuth strings reused it. Keep both transport contracts.
        if resetLegacyOutput { result = nil }
        let legacy = operations.read(query, &result)
        return Read(data: legacy == errSecSuccess ? result as? Data : nil,
                    source: "legacy", status: legacy, syncStatus: sync)
    }
    private func loadString(_ item: Item, kind: String, resetLegacyOutput: Bool, caller: String) -> String? {
        let read = syncFirst(item, resetLegacyOutput: resetLegacyOutput)
        // Successful sync Data ends lookup even if its UTF-8/JSON is invalid.
        let value = read.data.flatMap { String(data: $0, encoding: .utf8) }
        logger.info("read \(kind) \(item.context) \(read.diagnostic) hit=\(value != nil) valueLen=\(value?.count ?? 0) caller=\(caller)")
        return value
    }
    private func reportDelete(_ item: Item, kind: String, status: (legacy: OSStatus, sync: OSStatus), caller: String) {
        logger.info("delete \(kind) \(item.context) legacyStatus=\(status.legacy) syncStatus=\(status.sync) caller=\(caller)")
        notifyAuthChanged(item.instanceId)
    }
}
