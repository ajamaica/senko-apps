import UIKit
import os

/// Keeps the backend's copy of this device's push token current, only while a webhook needs it.
@MainActor final class PushRegistration {
    static let shared = PushRegistration(
        backend: .live,
        hasWebhooks: { AutomationStore.shared.automations.contains { $0.webhook != nil } },
        register: { UIApplication.shared.registerForRemoteNotifications() },
        defaults: .standard)

    private static let uploadedKey = "webhookPushToken"
    private let log = Logger(subsystem: "com.usesenko.app", category: "PushRegistration")
    private let backend: WebhookBackend
    private let hasWebhooks: () -> Bool
    private let register: () -> Void
    private let defaults: UserDefaults

    init(backend: WebhookBackend, hasWebhooks: @escaping () -> Bool, register: @escaping () -> Void,
         defaults: UserDefaults) {
        self.backend = backend
        self.hasWebhooks = hasWebhooks
        self.register = register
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
        guard hasWebhooks() else { return }
        register()
    }

    /// Uploads a token the backend does not have yet. A failure stores nothing, so the token the
    /// next `refresh` brings is uploaded again.
    func received(token: Data) async {
        let hex = token.map { String(format: "%02x", $0) }.joined()
        guard hex != defaults.string(forKey: Self.uploadedKey) else { return }
        do {
            try await backend.registerDevice(token: hex, environment: Self.environment)
            defaults.set(hex, forKey: Self.uploadedKey)
        } catch {
            log.error("Token upload failed: \(String(describing: error), privacy: .public)")
        }
    }

    func failed(_ error: Error) {
        log.error("No push token: \(error.localizedDescription, privacy: .public)")
    }
}
