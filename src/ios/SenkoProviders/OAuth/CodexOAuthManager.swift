import Foundation
import Combine
import Security
import UIKit
#if !targetEnvironment(macCatalyst)
import SafariServices
#endif

struct CodexTokenStorage: Codable, Sendable, RefreshableOAuthToken {
    var accessToken: String
    var refreshToken: String?
    var idToken: String?
    var expireDate: Date?
    var lastRefresh: Date?
    var accountId: String?
    var planType: String?
    var isExpired: Bool { expireDate.map { $0 < Date() } ?? false }
}

@MainActor
final class CodexOAuthManager: NSObject, ObservableObject {
    static let shared = CodexOAuthManager()
    static let legacyKeychainService = "com.usesenko.app.openai-oauth"
    static let legacyKeychainAccount = "token"
    @Published private(set) var isAuthenticating = false
    private var callbackServer: OAuthCallbackServer?
    #if !targetEnvironment(macCatalyst)
    private weak var safariVC: SFSafariViewController?
    #endif
    private let flights = OAuthRefreshSingleFlight<CodexTokenStorage>()
    private let logger = AppLogger(category: "CodexOAuth")

    func isAuthenticated(instanceId: String) -> Bool { stored(instanceId) != nil }
    func accountId(instanceId: String) -> String? { stored(instanceId)?.accountId }
    func planType(instanceId: String) -> String? { stored(instanceId)?.planType }
    func logout(instanceId: String) { ProviderKeychainHelper.deleteOAuthToken(instanceId: instanceId) }

    func login(instanceId: String) async throws {
        callbackServer?.stop()
        isAuthenticating = true
        let server = OAuthCallbackServer(port: 1455, callbackPath: "/auth/callback")
        callbackServer = server
        defer {
            isAuthenticating = false
            server.stop()
            #if !targetEnvironment(macCatalyst)
            safariVC?.dismiss(animated: true)
            #endif
        }
        let verifier = try OAuthPKCE.randomURLString(byteCount: 64)
        let state = try OAuthPKCE.randomURLString(byteCount: 32)
        try server.start()
        presentSafariViewController(url: CodexOAuthWire.authorizeURL(challenge: OAuthPKCE.challenge(verifier: verifier), state: state))
        let callback = try await withTaskCancellationHandler {
            try await server.waitForCallback(timeout: 300)
        } onCancel: { server.stop() }
        guard callback.state == state else {
            throw LLMError.providerError(message: AppLocalized("ChatGPT sign-in could not be verified. Please try again."))
        }
        let record = try await CodexOAuthWire.requestToken(body: CodexOAuthWire.codeBody(code: callback.code, verifier: verifier))
        ProviderKeychainHelper.saveOAuthToken(record, instanceId: instanceId)
    }
    func validAccessToken(instanceId: String) async throws -> String {
        guard var token = stored(instanceId) else { throw LLMError.invalidAPIKey() }
        if let refresh = token.refreshToken, let expiry = token.expireDate, expiry.timeIntervalSinceNow <= 300 {
            let existing = token
            do {
                token = try await flights.run(instanceId: instanceId) {
                    var updated = try await CodexOAuthWire.requestToken(body: CodexOAuthWire.refreshBody(refresh))
                    if updated.refreshToken == nil { updated.refreshToken = refresh }
                    ProviderKeychainHelper.saveOAuthToken(updated, instanceId: instanceId)
                    return updated
                }
            } catch {
                token = try OAuthRefreshCoordinator.resolveAfterRefreshFailure(providerName: "Codex",
                    staleRefreshToken: refresh, existingStorage: existing, error: error,
                    isFatal: { OAuthRefreshErrorClassifier.isTokenInvalid($0, fatalErrorCodes: ["invalid_grant", "invalid_token", "invalid_request", "unauthorized_client", "refresh_token_reused"]) },
                    loadCurrent: { self.stored(instanceId) }, deleteCredentials: { ProviderKeychainHelper.deleteOAuthToken(instanceId: instanceId) },
                    log: { self.logger.info($0) })
            }
        }
        guard !token.accessToken.isEmpty else { throw LLMError.invalidAPIKey() }
        return token.accessToken
    }
    /// Metadata decoding only. This does not authenticate or verify a JWT.
    static func decodeJWTPayload(_ jwt: String) -> [String: Any]? { CodexOAuthWire.decodeJWTPayload(jwt) }
    static func loadLegacyToken() -> CodexTokenStorage? {
        var query = legacyQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(CodexTokenStorage.self, from: data)
    }
    static func deleteLegacyToken() { SecItemDelete(legacyQuery as CFDictionary) }
    private static var legacyQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: legacyKeychainService, kSecAttrAccount as String: legacyKeychainAccount]
    }
    private func stored(_ id: String) -> CodexTokenStorage? { ProviderKeychainHelper.loadOAuthToken(instanceId: id, as: CodexTokenStorage.self) }
    private func presentSafariViewController(url: URL) {
        #if targetEnvironment(macCatalyst)
        UIApplication.shared.open(url)
        #else
        let browser = SFSafariViewController(url: url)
        safariVC = browser
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        var presenter = scene?.windows.first(where: \.isKeyWindow)?.rootViewController
        while let presented = presenter?.presentedViewController { presenter = presented }
        presenter?.present(browser, animated: true)
        #endif
    }
}
