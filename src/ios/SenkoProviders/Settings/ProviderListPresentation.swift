import SwiftUI

@MainActor struct ProviderListPresentation {
    let store: ProviderConfigStore

    func moveInstances(in type: ProviderType, from source: IndexSet, to destination: Int) {
        let positions = store.instances.indices.filter { store.instances[$0].providerType == type && store.instances[$0].id != SenkoManaged.instanceID }
        var ids = positions.map { store.instances[$0].id }
        ids.move(fromOffsets: source, toOffset: destination)
        var order = store.instances.map(\.id)
        for (position, id) in zip(positions, ids) { order[position] = id }
        store.reorderInstances(order)
    }
    static func maskKey(_ key: String) -> String {
        key.count > 8 ? String(key.prefix(6)) + "..." + String(key.suffix(4)) : "****"
    }
    static func probeOAuthAuthenticated(_ instance: ProviderInstance) -> Bool {
        if ProviderKeychainHelper.loadOAuthString(instanceId: instance.id, account: "manual-oauth-token") != nil { return true }
        switch instance.providerType {
        case .anthropic: return ClaudeOAuthManager.shared.isAuthenticated(instanceId: instance.id)
        case .openAI: return CodexOAuthManager.shared.isAuthenticated(instanceId: instance.id)
        case .gemini: return GeminiOAuthManager.shared.isAuthenticated(instanceId: instance.id)
        case .antigravity: return AntigravityOAuthManager.shared.isAuthenticated(instanceId: instance.id)
        case .openRouter: return OpenRouterOAuthManager.shared.isAuthenticated(instanceId: instance.id)
        case .xAI: return XAIOAuthManager.shared.isAuthenticated(instanceId: instance.id)
        case .kimiCode: return KimiOAuthManager.shared.isAuthenticated(instanceId: instance.id)
        case .openAIResponses, .apple, .unsupported: return false
        }
    }
    func display(_ instance: ProviderInstance) -> ProviderRowCredentialCache.Display {
        ProviderRowCredentialCache.shared.value(for: instance.id, revision: store.authRevision) {
            if instance.providerType == .apple { return .init(isConfigured: true, summary: AppLocalized("No API key needed")) }
            if instance.credentialType == .oauth {
                let authenticated = Self.probeOAuthAuthenticated(instance)
                return .init(isConfigured: authenticated, summary: AppLocalized(authenticated ? "Authenticated" : "Not authenticated"))
            }
            if let key = ProviderKeychainHelper.loadAPIKey(instanceId: instance.id), !key.isEmpty {
                return .init(isConfigured: true, summary: Self.maskKey(key))
            }
            return .init(isConfigured: instance.allowsEmptyAPIKey,
                         summary: AppLocalized(instance.allowsEmptyAPIKey ? "No API key needed" : "Not configured"))
        }
    }
}
