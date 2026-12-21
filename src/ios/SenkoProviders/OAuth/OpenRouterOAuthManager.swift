import Foundation
import Combine
import UIKit
#if !targetEnvironment(macCatalyst)
import SafariServices
#endif

@MainActor
final class OpenRouterOAuthManager: NSObject, ObservableObject {
    static let shared = OpenRouterOAuthManager()
    @Published private(set) var isAuthenticating = false
    private var callbackServer: OAuthCallbackServer?
    #if !targetEnvironment(macCatalyst)
    private weak var safariVC: SFSafariViewController?
    #endif

    func isAuthenticated(instanceId: String) -> Bool { ProviderKeychainHelper.loadAPIKey(instanceId: instanceId) != nil }
    func maskedToken(instanceId: String) -> String? {
        ProviderKeychainHelper.loadAPIKey(instanceId: instanceId).map { ClaudeOAuthManager.maskToken($0) }
    }
    func logout(instanceId: String) { ProviderKeychainHelper.deleteAPIKey(instanceId: instanceId) }
    func login(instanceId: String) async throws {
        callbackServer?.stop()
        isAuthenticating = true
        let server = OAuthCallbackServer(port: 3000)
        callbackServer = server
        defer {
            isAuthenticating = false
            server.stop()
            #if !targetEnvironment(macCatalyst)
            safariVC?.dismiss(animated: true)
            #endif
        }
        let verifier = try OAuthPKCE.randomURLString(byteCount: 96)
        try server.start()
        presentSafariViewController(url: OpenRouterOAuthWire.authorizeURL(challenge: OAuthPKCE.challenge(verifier: verifier)))
        let callback = try await withTaskCancellationHandler {
            try await server.waitForCallback(timeout: 300)
        } onCancel: { server.stop() }
        // OpenRouter's key-minting protocol uses PKCE and has no state parameter.
        let key = try await OpenRouterOAuthWire.exchange(code: callback.code, verifier: verifier)
        try Task.checkCancellation()
        ProviderKeychainHelper.saveAPIKey(key, instanceId: instanceId)
    }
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
