import Foundation

/// UI adapter for existing credential services. No token is retained by this value.
@MainActor struct ProviderDetailAccount {
    var signInTitle = "Sign In"
    var connected = false
    var detail: String?
    var deviceCode = false
    var login: @MainActor () async throws -> Void = {}
    var logout: @MainActor () -> Void = {}
    var copyToken: @MainActor () async throws -> String? = { nil }

    static func read(_ instance: ProviderInstance) -> Self {
        let id = instance.id
        var account = Self()
        switch instance.providerType {
        case .anthropic:
            let service = ClaudeOAuthManager.shared
            account = Self(signInTitle: "Sign in with Claude", connected: service.isAuthenticated(instanceId: id),
                detail: service.maskedToken(instanceId: id),
                login: { _ = try await service.login(instanceId: id) },
                logout: { service.logout(instanceId: id) },
                copyToken: { try await service.validAccessToken(instanceId: id) })
        case .openAI:
            let service = CodexOAuthManager.shared
            account = Self(signInTitle: "Sign in with OpenAI", connected: service.isAuthenticated(instanceId: id),
                detail: joined([service.planType(instanceId: id), shortID(service.accountId(instanceId: id))]),
                login: { _ = try await service.login(instanceId: id) },
                logout: { service.logout(instanceId: id) },
                copyToken: { try await service.validAccessToken(instanceId: id) })
        case .gemini, .antigravity:
            // Google sign-in was removed; offer the switch to a Gemini API key.
            account = Self(signInTitle: "Use an API Key", connected: false,
                detail: GoogleSignInRetirement.notice,
                login: { GoogleSignInRetirement.switchToAPIKey(instanceId: id) },
                logout: { GoogleSignInRetirement.forgetSignIn(instanceId: id) })
        case .openRouter:
            let service = OpenRouterOAuthManager.shared
            account = Self(signInTitle: "Sign in with OpenRouter", connected: service.isAuthenticated(instanceId: id),
                detail: service.maskedToken(instanceId: id),
                login: { _ = try await service.login(instanceId: id) },
                logout: { service.logout(instanceId: id) },
                copyToken: { ProviderKeychainHelper.loadAPIKey(instanceId: id) })
        case .xAI:
            let service = XAIOAuthManager.shared
            account = Self(signInTitle: "Sign in with xAI", connected: service.isAuthenticated(instanceId: id),
                detail: joined([service.email(instanceId: id), shortID(service.accountId(instanceId: id))]),
                login: { _ = try await service.login(instanceId: id) },
                logout: { service.logout(instanceId: id) },
                copyToken: { try await service.validAccessToken(instanceId: id) })
        case .kimiCode:
            let service = KimiOAuthManager.shared
            account = Self(signInTitle: "Sign in with Kimi Code", connected: service.isAuthenticated(instanceId: id),
                deviceCode: true, logout: { service.logout(instanceId: id) },
                copyToken: { try await service.validAccessToken(instanceId: id) })
        case .openAIResponses: account.detail = AppLocalized("Not applicable")
        case .apple, .unsupported: account.detail = AppLocalized("Unsupported in this app version")
        }
        if ProviderKeychainHelper.loadOAuthString(instanceId: id, account: "manual-oauth-token") != nil {
            account.connected = true
            account.detail = AppLocalized("Authenticated (manual token)")
        } else if !account.connected && ![.openAIResponses, .apple, .unsupported, .gemini, .antigravity].contains(instance.providerType) {
            account.detail = nil
        }
        return account
    }

    var statusText: String { detail ?? AppLocalized(connected ? "Authenticated" : "Not authenticated") }
    private static func joined(_ parts: [String?]) -> String? {
        let available = parts.compactMap { $0 }
        return available.isEmpty ? nil : available.joined(separator: " · ")
    }
    private static func shortID(_ id: String?) -> String? { id.map { "ID: \($0.prefix(8))..." } }
}
