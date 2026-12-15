import Foundation
import Security

/// Google sign-in (Gemini and Antigravity OAuth) was removed in 2.0. Gemini
/// works with an API key. This file keeps saved data readable and moves
/// existing sign-in providers over to an API key without touching any other
/// provider.
enum GoogleSignInRetirement {
    static var notice: String { AppLocalized("Google sign-in is no longer supported. Use a Gemini API key instead.") }

    static var error: LLMError { .invalidAPIKey(detail: notice) }

    /// Keychain accounts that only Google sign-in wrote.
    static let signInAccounts = ["oauth-email", "oauth-gcp-project", "oauth-base-url"]

    /// True for a provider that depended on Google sign-in and has no other
    /// credential that still works (a pasted Gemini token still does).
    static func isRetired(_ instance: ProviderInstance, hasManualToken: Bool) -> Bool {
        switch instance.providerType {
        case .antigravity: true
        case .gemini: instance.credentialType == .oauth && !hasManualToken
        default: false
        }
    }

    /// The same provider set up for a Gemini API key. Antigravity has no
    /// API-key mode, so it becomes a Gemini provider on the official endpoint.
    static func apiKeyReplacement(for source: ProviderInstance) -> ProviderInstance {
        let antigravity = source.providerType == .antigravity
        return ProviderInstance(
            id: source.id, label: source.label, providerType: .gemini, credentialType: .apiKey,
            isEnabled: source.isEnabled, createdAt: source.createdAt,
            customBaseURL: antigravity ? nil : source.customBaseURL,
            appendV1Suffix: antigravity ? true : source.appendV1Suffix,
            imageEndpointMode: source.imageEndpointMode, imageEndpointResolved: source.imageEndpointResolved,
            customUserAgent: source.customUserAgent, azureMode: source.azureMode,
            unknownProviderTypeRaw: source.unknownProviderTypeRaw)
    }

    /// Drops the stored Google sign-in and switches the provider to an API
    /// key, so the detail screen shows the key field next.
    @MainActor static func switchToAPIKey(instanceId: String, store: ProviderConfigStore = .shared) {
        guard let current = store.instance(for: instanceId) else { return }
        forgetSignIn(instanceId: instanceId)
        let replacement = apiKeyReplacement(for: current)
        if replacement.customBaseURL != current.customBaseURL {
            // An open detail screen still holds the old endpoint as a draft and
            // would write it back; see ProviderDetailSetting.
            ProviderDetailSetting.rememberClearedEndpoint(current.customBaseURL, id: instanceId)
        }
        store.updateInstance(replacement)
    }

    static func forgetSignIn(instanceId: String) {
        ProviderKeychainHelper.deleteOAuthToken(instanceId: instanceId)
        for account in signInAccounts {
            ProviderKeychainHelper.deleteOAuthString(instanceId: instanceId, account: account)
        }
    }
}

// MARK: - Saved data

/// Token record written by Gemini sign-in. Kept so backups, share codes and
/// saved logins still decode. Dates use Foundation's default encoding
/// (seconds since 2001-01-01).
struct GeminiTokenStorage: Codable, Equatable {
    var accessToken: String
    var refreshToken: String?
    var expireDate: Date?
    var lastRefresh: Date?

    var isExpired: Bool { expireDate.map { $0 < Date() } ?? false }
}

// MARK: - Compatibility surface for code not yet rewritten

/// Stand-in for the removed Gemini sign-in. Provider construction and model
/// listing still ask it for a token; it always refuses with the retirement
/// notice, so an old sign-in provider fails with a clear message instead of
/// a Google error.
@MainActor final class GeminiOAuthManager: ObservableObject {
    static let shared = GeminiOAuthManager()

    /// Never true; kept for views that still observe it.
    @Published private(set) var isAuthenticating = false

    static let legacyEmailKey = "com.usesenko.app.gemini-email"
    static let legacyProjectIDKey = "com.usesenko.app.gemini-gcp-project"
    private static let legacyService = "com.usesenko.app.gemini-oauth"

    func isAuthenticated(instanceId: String) -> Bool { false }
    func validAccessToken(instanceId: String) async throws -> String { throw GoogleSignInRetirement.error }
    func login(instanceId: String) async throws { throw GoogleSignInRetirement.error }
    func discoverProjectIfNeeded(instanceId: String) async {}
    func gcpProjectID(instanceId: String) -> String? { nil }
    func userEmail(instanceId: String) -> String? { nil }
    func logout(instanceId: String) { GoogleSignInRetirement.forgetSignIn(instanceId: instanceId) }

    /// The pre-instance single-account login, read once by the legacy migration.
    nonisolated static func loadLegacyToken() -> GeminiTokenStorage? {
        var result: AnyObject?
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: legacyService, kSecAttrAccount as String: "token",
                                    kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(GeminiTokenStorage.self, from: data)
    }

    nonisolated static func deleteLegacyToken() {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: legacyService, kSecAttrAccount as String: "token"]
        SecItemDelete(query as CFDictionary)
    }
}

/// Stand-in for the removed Antigravity sign-in; see `GeminiOAuthManager`.
@MainActor final class AntigravityOAuthManager: ObservableObject {
    static let shared = AntigravityOAuthManager()

    /// Cloud Code bases the Antigravity provider and model list still default to.
    nonisolated static let cloudCodeBaseURLs = ["https://daily-cloudcode-pa.sandbox.googleapis.com", "https://cloudcode-pa.googleapis.com"]

    func isAuthenticated(instanceId: String) -> Bool { false }
    func validAccessToken(instanceId: String) async throws -> String { throw GoogleSignInRetirement.error }
    func login(instanceId: String) async throws { throw GoogleSignInRetirement.error }
    func discoverProjectIfNeeded(instanceId: String) async {}
    func projectID(instanceId: String) -> String? { nil }
    func resolvedBaseURL(instanceId: String) -> String? { nil }
    func userEmail(instanceId: String) -> String? { nil }
    func logout(instanceId: String) { GoogleSignInRetirement.forgetSignIn(instanceId: instanceId) }
}
