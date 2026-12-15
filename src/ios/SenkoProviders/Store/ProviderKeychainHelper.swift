import Foundation

enum ProviderKeychainHelper {
    private static let storage = ProviderKeychainStorage { id in
        ProviderCredentialCache.shared.invalidate(id)
        Task { @MainActor in ProviderConfigStore.shared.credentialsDidChange() }
    }
    static func apiKeySavedAt(instanceId: String) -> Date { storage.apiKeySavedAt(instanceId: instanceId) }
    static func stampAPIKeySavedAt(_ date: Date, instanceId: String) { storage.stampAPIKeySavedAt(date, instanceId: instanceId) }
    static func saveAPIKey(_ key: String, instanceId: String, caller: String = #function) { storage.saveAPIKey(key, instanceId: instanceId, caller: caller) }
    static func loadAPIKey(instanceId: String, caller: String = #function) -> String? { storage.loadAPIKey(instanceId: instanceId, caller: caller) }
    static func deleteAPIKey(instanceId: String, caller: String = #function) { storage.deleteAPIKey(instanceId: instanceId, caller: caller) }
    static func saveRawOAuthToken(_ data: Data, instanceId: String) { storage.saveRawOAuthToken(data, instanceId: instanceId) }
    static func loadRawOAuthToken(instanceId: String) -> Data? { storage.loadRawOAuthToken(instanceId: instanceId) }
    static func saveOAuthToken<T: Codable>(_ token: T, instanceId: String, caller: String = #function) { storage.saveOAuthToken(token, instanceId: instanceId, caller: caller) }
    static func loadOAuthToken<T: Codable>(instanceId: String, as type: T.Type, caller: String = #function) -> T? { storage.loadOAuthToken(instanceId: instanceId, as: type, caller: caller) }
    static func deleteOAuthToken(instanceId: String, caller: String = #function) { storage.deleteOAuthToken(instanceId: instanceId, caller: caller) }
    static func saveOAuthString(_ value: String, instanceId: String, account: String, caller: String = #function) { storage.saveOAuthString(value, instanceId: instanceId, account: account, caller: caller) }
    static func loadOAuthString(instanceId: String, account: String, caller: String = #function) -> String? { storage.loadOAuthString(instanceId: instanceId, account: account, caller: caller) }
    static func deleteOAuthString(instanceId: String, account: String, caller: String = #function) { storage.deleteOAuthString(instanceId: instanceId, account: account, caller: caller) }
}
