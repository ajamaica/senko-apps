import Foundation
import Combine
import UIKit
#if !targetEnvironment(macCatalyst)
import SafariServices
#endif

@MainActor
final class XAIOAuthManager: NSObject, ObservableObject {
    static let shared = XAIOAuthManager()
    @Published private(set) var isAuthenticating = false
    private var callbackServer: OAuthCallbackServer?
    #if !targetEnvironment(macCatalyst)
    private weak var safariVC: SFSafariViewController?
    #endif
    private let flights = OAuthRefreshSingleFlight<XAITokenStorage>()
    private let logger = AppLogger(category: "XAIOAuth")

    func isAuthenticated(instanceId: String) -> Bool { stored(instanceId) != nil }
    func email(instanceId: String) -> String? { stored(instanceId)?.email }
    func accountId(instanceId: String) -> String? { stored(instanceId)?.accountId }
    func logout(instanceId: String) {
        ProviderKeychainHelper.deleteOAuthToken(instanceId: instanceId)
        objectWillChange.send()
    }
    func login(instanceId: String) async throws {
        guard !isAuthenticating else { return }
        callbackServer?.stop()
        isAuthenticating = true
        defer {
            isAuthenticating = false
            callbackServer?.stop()
            #if !targetEnvironment(macCatalyst)
            safariVC?.dismiss(animated: true)
            #endif
        }
        let discovery = try await XAIOAuthWire.discover()
        let verifier = try OAuthPKCE.randomBytes(count: 32).map { String(format: "%02x", $0) }.joined()
        let challenge = OAuthPKCE.challenge(verifier: verifier)
        let state = try OAuthPKCE.randomURLString(byteCount: 32)
        let nonce = try OAuthPKCE.randomURLString(byteCount: 32)
        let server = OAuthCallbackServer(port: 56121, optionsCORSAllowedHosts: Set(["auth.x.ai", "accounts.x.ai"]))
        callbackServer = server
        try server.start()
        presentSafariViewController(url: try XAIOAuthWire.authorizeURL(endpoint: discovery.authorizationEndpoint, challenge: challenge, state: state, nonce: nonce))
        let callback = try await withTaskCancellationHandler {
            try await server.waitForCallback(timeout: 300)
        } onCancel: { server.stop() }
        guard callback.state == state else {
            throw LLMError.providerError(message: AppLocalized("xAI sign-in could not be verified. Please try again."))
        }
        let token = try await XAIOAuthWire.requestToken(endpoint: discovery.tokenEndpoint,
            fields: XAIOAuthWire.codeFields(code: callback.code, verifier: verifier, challenge: challenge))
        try Task.checkCancellation()
        ProviderKeychainHelper.saveOAuthToken(token, instanceId: instanceId)
        objectWillChange.send()
    }
    func validAccessToken(instanceId: String) async throws -> String {
        guard var token = stored(instanceId) else { throw LLMError.invalidAPIKey() }
        if let refresh = token.refreshToken, let expiry = token.expireDate, expiry.timeIntervalSinceNow <= 300 {
            let previous = token
            do {
                token = try await flights.run(instanceId: instanceId) {
                    let endpoint: String
                    if let cached = previous.tokenEndpoint { endpoint = cached }
                    else { endpoint = try await XAIOAuthWire.discover().tokenEndpoint }
                    let updated = try await XAIOAuthWire.requestToken(endpoint: endpoint,
                        fields: XAIOAuthWire.refreshFields(refresh), previousRefresh: refresh)
                    ProviderKeychainHelper.saveOAuthToken(updated, instanceId: instanceId)
                    return updated
                }
            } catch {
                token = try OAuthRefreshCoordinator.resolveAfterRefreshFailure(providerName: "xAI",
                    staleRefreshToken: refresh, existingStorage: previous, error: error,
                    isFatal: { OAuthRefreshErrorClassifier.isTokenInvalid($0, fatalErrorCodes: ["invalid_grant", "invalid_token", "invalid_request", "unauthorized_client", "refresh_token_reused"]) },
                    loadCurrent: { self.stored(instanceId) }, deleteCredentials: { ProviderKeychainHelper.deleteOAuthToken(instanceId: instanceId) },
                    log: { self.logger.info($0) })
            }
        }
        guard !token.accessToken.isEmpty else { throw LLMError.invalidAPIKey() }
        return token.accessToken
    }
    private func stored(_ id: String) -> XAITokenStorage? { ProviderKeychainHelper.loadOAuthToken(instanceId: id, as: XAITokenStorage.self) }
    private func presentSafariViewController(url: URL) {
        #if targetEnvironment(macCatalyst)
        UIApplication.shared.open(url)
        #else
        let browser = SFSafariViewController(url: url)
        browser.delegate = self
        safariVC = browser
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        var presenter = scene?.windows.first(where: \.isKeyWindow)?.rootViewController
        while let presented = presenter?.presentedViewController { presenter = presented }
        presenter?.present(browser, animated: true)
        #endif
    }
}

#if !targetEnvironment(macCatalyst)
extension XAIOAuthManager: SFSafariViewControllerDelegate {
    nonisolated func safariViewControllerDidFinish(_ controller: SFSafariViewController) {
        Task { @MainActor [weak self] in self?.callbackServer?.stop() }
    }
}
#endif
