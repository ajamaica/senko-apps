import UIKit
import os

/// Keeps the backend's copy of this device's push token current, only while a webhook needs it.
@MainActor final class PushRegistration {
    static let shared = PushRegistration(
        backend: .live,
        hasWebhooks: { AutomationStore.shared.automations.contains { $0.webhook != nil } },
        account: { SenkoSessionStore.shared.accountIdentifier },
        register: { UIApplication.shared.registerForRemoteNotifications() },
        unregister: { UIApplication.shared.unregisterForRemoteNotifications() },
        defaults: .standard)

    /// What was last uploaded, and for which account: `["account": …, "token": …]`.
    private static let uploadedKey = "webhookPushToken"
    private static let removalLimit = Duration.seconds(5)
    private let log = Logger(subsystem: "com.usesenko.app", category: "PushRegistration")
    private let backend: WebhookBackend
    private let hasWebhooks: () -> Bool
    private let account: () -> String?
    private let register: () -> Void
    private let unregister: () -> Void
    private let defaults: UserDefaults

    init(backend: WebhookBackend, hasWebhooks: @escaping () -> Bool, account: @escaping () -> String?,
         register: @escaping () -> Void, unregister: @escaping () -> Void, defaults: UserDefaults) {
        self.backend = backend
        self.hasWebhooks = hasWebhooks
        self.account = account
        self.register = register
        self.unregister = unregister
        self.defaults = defaults
    }

    /// Which push service issued the token: a debug build's comes from the sandbox.
    static var environment: String {
        #if DEBUG
        "development"
        #else
        "production"
        #endif
    }

    /// Asks the system for the token, which arrives at `received(token:)`.
    func refresh() {
        // Signed out, the automations are still here; registering would bring the old account's events back.
        guard hasWebhooks(), account() != nil else { return }
        register()
    }

    /// Uploads a token the signed-in account does not have yet. A failure stores nothing, so the
    /// token the next `refresh` brings is uploaded again.
    func received(token: Data) async {
        guard let account = account() else { return }
        let hex = token.map { String(format: "%02x", $0) }.joined()
        let upload = ["account": account, "token": hex]
        guard upload != uploaded else { return }
        do {
            try await backend.registerDevice(token: hex, environment: Self.environment)
            defaults.set(upload, forKey: Self.uploadedKey)
        } catch {
            log.error("Token upload failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// Stops the leaving account's notifications. The phone stops listening first, since an expired
    /// session cannot remove the token; `refresh` registers again. A phone that never needed a token
    /// keeps its registration, which iCloud sync's silent pushes use. The token is forgotten
    /// whether or not the backend answers. `leaving` carries that account's own credentials, for
    /// a caller that clears the session without waiting.
    func signedOut(using leaving: WebhookBackend? = nil) async {
        if uploaded != nil || hasWebhooks() { unregister() }
        guard let token = uploaded?["token"] else { return }
        defaults.removeObject(forKey: Self.uploadedKey)
        let backend = leaving ?? self.backend
        let removal = Task { try await backend.removeDevice(token: token) }
        let limit = Task {
            try await Task.sleep(for: Self.removalLimit)
            removal.cancel()
        }
        defer { limit.cancel() }
        do {
            try await removal.value
        } catch {
            log.error("Token removal failed: \(String(describing: error), privacy: .public)")
        }
    }

    private var uploaded: [String: String]? {
        defaults.dictionary(forKey: Self.uploadedKey) as? [String: String]
    }

    func failed(_ error: Error) {
        log.error("No push token: \(error.localizedDescription, privacy: .public)")
    }
}

extension WebhookBackend {
    /// Calls with a token already in hand and never asks the session store, so it still works
    /// while that session is being cleared and cannot sign anything out itself.
    static func holding(token: String, base: URL) -> WebhookBackend {
        WebhookBackend(dependencies: .init(prepareBackend: {}, baseURL: { base }, accessToken: { _ in token },
                                           send: Dependencies.live.send))
    }
}
