import Foundation

extension ProviderConfigStore {
    func exportInstanceJSON(_ instanceId: String) -> String? {
        guard let instance = instance(for: instanceId) else { return nil }
        func token<T: Codable>(_ type: T.Type) -> Data? {
            ProviderKeychainHelper.loadOAuthToken(instanceId: instanceId, as: type).flatMap { try? JSONEncoder().encode($0) }
        }
        let oauth: Data?
        switch instance.providerType {
        case .anthropic: oauth = token(ClaudeTokenStorage.self)
        case .openAI: oauth = token(CodexTokenStorage.self)
        case .gemini: oauth = token(GeminiTokenStorage.self)
        case .xAI: oauth = token(XAITokenStorage.self)
        case .kimiCode: oauth = token(KimiTokenStorage.self)
        default: oauth = nil
        }
        let credentials = ProviderShareCodec.Credentials(apiKey: ProviderKeychainHelper.loadAPIKey(instanceId: instanceId),
            manualOAuthToken: ProviderKeychainHelper.loadOAuthString(instanceId: instanceId, account: "manual-oauth-token"),
            oauthToken: oauth,
            oauthEmail: instance.providerType == .gemini ? ProviderKeychainHelper.loadOAuthString(instanceId: instanceId, account: "oauth-email") : nil,
            oauthGcpProject: instance.providerType == .gemini ? ProviderKeychainHelper.loadOAuthString(instanceId: instanceId, account: "oauth-gcp-project") : nil)
        return ProviderShareCodec.encode(instance: instance, entries: entries(for: instanceId), credentials: credentials)
    }
    @discardableResult func importInstanceJSON(_ json: String) -> String? {
        guard let imported = ProviderShareCodec.decode(json, existingLabels: Set(instances.map(\.label))) else { return nil }
        let id = imported.instance.id
        imported.forEachCredential(decodeJWT: CodexOAuthManager.decodeJWTPayload) { credential in
            switch credential {
            case .apiKey(let key): ProviderKeychainHelper.saveAPIKey(key, instanceId: id)
            case .string(let account, let value): ProviderKeychainHelper.saveOAuthString(value, instanceId: id, account: account)
            case .oauth(let token):
                switch token {
                case .claude(let value): ProviderKeychainHelper.saveOAuthToken(value, instanceId: id)
                case .codex(let value): ProviderKeychainHelper.saveOAuthToken(value, instanceId: id)
                case .gemini(let value): ProviderKeychainHelper.saveOAuthToken(value, instanceId: id)
                case .xai(let value): ProviderKeychainHelper.saveOAuthToken(value, instanceId: id)
                case .kimi(let value): ProviderKeychainHelper.saveOAuthToken(value, instanceId: id)
                }
            }
        }
        var next = config; next.instances.append(imported.instance); commit(next)
        imported.forEachModel(infer: { $0.withInferredModality() }) { _ = addEntry($0) }
        if entries(for: id).isEmpty { Task { await refreshModels(for: imported.instance) } }
        return imported.instance.label
    }
}
