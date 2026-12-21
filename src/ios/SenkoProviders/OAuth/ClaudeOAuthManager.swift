import Foundation
import Combine
import CryptoKit
import Security
import UIKit
#if !targetEnvironment(macCatalyst)
import SafariServices
#endif

@MainActor
final class ClaudeOAuthManager: NSObject, ObservableObject {
    static let shared = ClaudeOAuthManager()
    static let legacyKeychainService = "com.usesenko.app.claude-oauth"
    static let legacyKeychainAccount = "token"
    @Published private(set) var isAuthenticating = false

    private let refreshes = OAuthRefreshSingleFlight<ClaudeTokenStorage>()
    private var callbackServer: OAuthCallbackServer?
    #if !targetEnvironment(macCatalyst)
    private weak var safariVC: SFSafariViewController?
    #endif

    func isAuthenticated(instanceId: String) -> Bool { stored(instanceId) != nil }
    func maskedToken(instanceId: String) -> String? { stored(instanceId).map { Self.maskToken($0.accessToken) } }
    static func maskToken(_ token: String) -> String {
        guard token.count > 4 else { return String(repeating: "*", count: token.count) }
        let visible = min(10, token.count / 3)
        return token.prefix(visible) + String(repeating: "*", count: 10) + token.suffix(visible)
    }

    func login(instanceId: String) async throws {
        callbackServer?.stop()
        isAuthenticating = true
        let server = OAuthCallbackServer(port: 54545)
        callbackServer = server
        defer {
            isAuthenticating = false
            server.stop()
            #if !targetEnvironment(macCatalyst)
            safariVC?.dismiss(animated: true)
            #endif
        }
        let verifier = try ClaudeOAuthWire.randomURLString(byteCount: 96)
        let state = try ClaudeOAuthWire.randomURLString(byteCount: 32)
        let challenge = ClaudeOAuthWire.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        try server.start()
        presentSafariViewController(url: ClaudeOAuthWire.authorizeURL(challenge: challenge, state: state))
        let callback = try await withTaskCancellationHandler {
            try await server.waitForCallback(timeout: 300)
        } onCancel: { server.stop() }
        guard callback.state == state else {
            throw LLMError.providerError(message: AppLocalized("Claude sign-in could not be verified. Please try again."))
        }
        let token = try await ClaudeOAuthWire.requestToken(body: ClaudeOAuthWire.codeBody(code: callback.code, verifier: verifier, state: state))
        ProviderKeychainHelper.saveOAuthToken(token, instanceId: instanceId)
    }

    func logout(instanceId: String) { ProviderKeychainHelper.deleteOAuthToken(instanceId: instanceId) }

    func validAccessToken(instanceId: String) async throws -> String {
        guard var token = stored(instanceId) else { throw LLMError.invalidAPIKey() }
        if let refresh = token.refreshToken, let expiry = token.expireDate, expiry.timeIntervalSinceNow <= 300 {
            token = try await refreshSingleFlight(instanceId: instanceId, staleRefreshToken: refresh, existingStorage: token) { value in
                var updated = try await ClaudeOAuthWire.requestToken(body: ClaudeOAuthWire.refreshBody(value))
                if updated.refreshToken == nil { updated.refreshToken = value }
                return updated
            }
        }
        guard !token.accessToken.isEmpty else { throw LLMError.invalidAPIKey() }
        return token.accessToken
    }

    func refreshSingleFlight(
        instanceId: String, staleRefreshToken: String, existingStorage: ClaudeTokenStorage,
        perform: @escaping (String) async throws -> ClaudeTokenStorage
    ) async throws -> ClaudeTokenStorage {
        do {
            return try await refreshes.run(instanceId: instanceId) {
                let updated = try await perform(staleRefreshToken)
                ProviderKeychainHelper.saveOAuthToken(updated, instanceId: instanceId)
                return updated
            }
        } catch {
            return try ClaudeOAuthRefreshCoordinator.resolveAfterRefreshFailure(
                staleRefreshToken: staleRefreshToken, existingStorage: existingStorage, error: error,
                isFatal: { OAuthRefreshErrorClassifier.isTokenInvalid($0, fatalErrorCodes: ["invalid_grant", "invalid_token", "invalid_request", "unauthorized_client"]) },
                loadCurrent: { self.stored(instanceId) },
                deleteCredentials: { ProviderKeychainHelper.deleteOAuthToken(instanceId: instanceId) })
        }
    }

    static func loadLegacyToken() -> ClaudeTokenStorage? {
        var query = legacyQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(ClaudeTokenStorage.self, from: data)
    }
    static func deleteLegacyToken() { SecItemDelete(legacyQuery as CFDictionary) }
    private static var legacyQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: legacyKeychainService,
         kSecAttrAccount as String: legacyKeychainAccount]
    }
    private func stored(_ id: String) -> ClaudeTokenStorage? {
        ProviderKeychainHelper.loadOAuthToken(instanceId: id, as: ClaudeTokenStorage.self)
    }
    private func presentSafariViewController(url: URL) {
        #if targetEnvironment(macCatalyst)
        UIApplication.shared.open(url)
        #else
        let browser = SFSafariViewController(url: url)
        safariVC = browser
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        var presenter = windows.first(where: \.isKeyWindow)?.rootViewController
        while let presented = presenter?.presentedViewController { presenter = presented }
        presenter?.present(browser, animated: true)
        #endif
    }
}
