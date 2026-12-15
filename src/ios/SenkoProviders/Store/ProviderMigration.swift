import Foundation
import Security

@MainActor
enum ProviderMigration {
    static func migrateIfNeeded(store: ProviderConfigStore) {
        let preferences = UserDefaults.standard
        let instancesFlag = "com.usesenko.app.provider-migration-v1-done"
        let oauthFlag = "com.usesenko.app.provider-migration-oauth-v2-done"
        if !preferences.bool(forKey: instancesFlag) {
            importSingletons(into: store)
            preferences.set(true, forKey: instancesFlag)
        }
        if !preferences.bool(forKey: oauthFlag) {
            transferTokens(in: store, preferences: preferences)
            preferences.set(true, forKey: oauthFlag)
        }
    }

    private static func legacyString(service: String, account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.usesenko.app." + service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let bytes = result as? Data else { return nil }
        return String(data: bytes, encoding: .utf8)
    }

    private static func importSingletons(into store: ProviderConfigStore) {
        var imported = ProviderConfig.empty
        let active = legacyString(service: "active-provider", account: "auth-mode")
        var selected: [String] = []
        func append(_ type: ProviderType, _ credential: ProviderCredential, label: String, mode: String, key: String? = nil) {
            let instance = ProviderInstance(label: label, providerType: type, credentialType: credential)
            let entries = type.builtInModels.map { ModelEntry(providerInstanceId: instance.id, model: $0) }
            imported.instances.append(instance)
            imported.modelEntries.append(contentsOf: entries)
            if let key { ProviderKeychainHelper.saveAPIKey(key, instanceId: instance.id) }
            if active == mode { selected = entries.map(\.id) }
        }
        if let key = legacyString(service: "anthropic-api-key", account: "api-key") {
            append(.anthropic, .apiKey, label: "Anthropic API Key", mode: "API Key", key: key)
        }
        if ClaudeOAuthManager.loadLegacyToken() != nil {
            append(.anthropic, .oauth, label: "Claude OAuth", mode: "OAuth")
        }
        if let key = legacyString(service: "gemini-api-key", account: "api-key") {
            append(.gemini, .apiKey, label: "Gemini API Key", mode: "Gemini API Key", key: key)
        }
        if GeminiOAuthManager.loadLegacyToken() != nil {
            append(.gemini, .oauth, label: "Gemini OAuth", mode: "Gemini OAuth")
        }
        if let key = legacyString(service: "openai-api-key", account: "api-key") {
            append(.openAI, .apiKey, label: "OpenAI API Key", mode: "OpenAI API Key", key: key)
        }
        if CodexOAuthManager.loadLegacyToken() != nil {
            append(.openAI, .oauth, label: "Codex OAuth", mode: "Codex OAuth")
        }
        // Fresh installations and devices with only modern settings have nothing
        // to import. In particular, absence of the old flag must not erase them.
        guard !imported.instances.isEmpty else { return }
        if !selected.isEmpty {
            // Preserve the legacy active-provider group membership. The former
            // colon-suffix filter never narrowed the current slash-form IDs.
            let group = ModelGroup(name: "Default", memberEntryIds: selected)
            imported.modelGroups = [group]
            imported.defaultPrimaryGroupId = group.id
        }
        store.applyConfig(imported)
    }

    private static func transferTokens(in store: ProviderConfigStore, preferences: UserDefaults) {
        func move<T: Codable>(_ type: T.Type, to id: String, read: () -> T?, remove: () -> Void) -> Bool {
            guard ProviderKeychainHelper.loadOAuthToken(instanceId: id, as: type) == nil,
                  let token = read() else { return false }
            ProviderKeychainHelper.saveOAuthToken(token, instanceId: id)
            remove()
            return true
        }
        for instance in store.instances where instance.credentialType == .oauth {
            switch instance.providerType {
            case .anthropic:
                _ = move(ClaudeTokenStorage.self, to: instance.id, read: ClaudeOAuthManager.loadLegacyToken, remove: ClaudeOAuthManager.deleteLegacyToken)
            case .gemini:
                if ProviderKeychainHelper.loadOAuthToken(instanceId: instance.id, as: GeminiTokenStorage.self) == nil {
                    _ = move(GeminiTokenStorage.self, to: instance.id, read: GeminiOAuthManager.loadLegacyToken, remove: GeminiOAuthManager.deleteLegacyToken)
                    for (key, account) in [(GeminiOAuthManager.legacyEmailKey, "oauth-email"), (GeminiOAuthManager.legacyProjectIDKey, "oauth-gcp-project")] {
                        if let value = preferences.string(forKey: key) {
                            ProviderKeychainHelper.saveOAuthString(value, instanceId: instance.id, account: account)
                            preferences.removeObject(forKey: key)
                        }
                    }
                }
            case .openAI:
                _ = move(CodexTokenStorage.self, to: instance.id, read: CodexOAuthManager.loadLegacyToken, remove: CodexOAuthManager.deleteLegacyToken)
            default: break
            }
        }
    }
}
