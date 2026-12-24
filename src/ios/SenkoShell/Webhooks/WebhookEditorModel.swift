import SwiftUI
import UserNotifications

/// Keeps a saved automation and its server webhook in step.
///
/// The server must succeed before a webhook is created, given a new URL or removed, so a live URL is
/// never left behind. A rename or on/off change is saved at once and retried until the server has it.
/// Creating, changing and reading webhooks needs a subscription; removing one does not.
@MainActor @Observable final class WebhookEditorModel {
    private let backend: WebhookBackend
    private let store: AutomationStore
    private let isSubscriber: () -> Bool
    private let webhookSaved: () async -> Void

    private(set) var events: [WebhookEvent] = []
    var message: String?
    private(set) var working = false

    init(backend: WebhookBackend, store: AutomationStore, isSubscriber: @escaping () -> Bool,
         webhookSaved: @escaping () async -> Void = WebhookEditorModel.enableNotifications) {
        self.backend = backend
        self.store = store
        self.isSubscriber = isSubscriber
        self.webhookSaved = webhookSaved
    }

    convenience init() {
        self.init(backend: .live, store: .shared,
                  isSubscriber: { WebhookEditorModel.isSubscriber(SenkoPurchases.shared.account) })
    }

    static func isSubscriber(_ account: SenkoBillingAccount?) -> Bool {
        guard let account else { return false }
        return account.subscriptionActive
            || (account.entitlementSource == "development" && account.accessActive == true)
    }

    /// The webhook is always the store's own: the draft is a snapshot and may hold an old one.
    /// Returns nil when nothing could be saved.
    func save(_ draft: SenkoAutomation, wantsWebhook: Bool) async -> SenkoAutomation? {
        guard begin() else { return nil }
        defer { working = false }
        let stored = store.automation(id: draft.id)
        var next = draft
        next.webhook = stored?.webhook
        // The webhook switch wins: a place found after it was turned on must not remove the URL.
        if wantsWebhook { next.place = nil }

        guard wantsWebhook else {
            if let webhook = next.webhook {
                guard await removeFromServer(webhook.id) else { return nil }
                next.webhook = nil
                events = []
            }
            store.save(next)
            return next
        }

        if next.webhook != nil {
            if stored?.name != next.name || stored?.enabled != next.enabled { next.webhook?.needsSync = true }
            store.save(next)
            await sync(next.id)
            return store.automation(id: next.id)
        }

        guard isSubscriber() else {
            message = explanation(.subscriptionRequired)
            return nil
        }
        do {
            next.webhook = try await newWebhook(for: next)
            store.save(next)
        } catch {
            report(error)
            return nil
        }
        await sync(next.id)
        await webhookSaved()
        return store.automation(id: next.id)
    }

    func regenerate(_ automation: SenkoAutomation) async -> SenkoAutomation? {
        guard isSubscriber(), let webhook = store.automation(id: automation.id)?.webhook, begin() else { return nil }
        defer { working = false }
        do {
            var replacement = webhook
            do {
                guard let url = try await backend.regenerate(webhook.id).url else { throw WebhookError.server(200) }
                replacement.url = url
            } catch WebhookError.notFound {
                // Deleted from another device: the same automation gets a new one.
                guard let current = store.automation(id: automation.id) else { return nil }
                replacement = try await newWebhook(for: current)
                events = []
            }
            guard var current = store.automation(id: automation.id), current.webhook?.id == webhook.id else { return nil }
            current.webhook = replacement
            store.save(current)
            await sync(current.id)
            return store.automation(id: current.id)
        } catch {
            report(error)
            return nil
        }
    }

    func delete(_ automation: SenkoAutomation) async -> Bool {
        guard begin() else { return false }
        defer { working = false }
        if let webhook = store.automation(id: automation.id)?.webhook {
            guard await removeFromServer(webhook.id) else { return false }
        }
        store.delete(id: automation.id)
        return true
    }

    /// Quiet on failure: the list is extra, and the next visit asks again.
    func loadEvents(for automation: SenkoAutomation) async {
        guard isSubscriber(), let webhook = store.automation(id: automation.id)?.webhook else {
            events = []
            return
        }
        if let loaded = try? await backend.events(of: webhook.id) { events = loaded }
    }

    func syncPending() async {
        for automation in store.automations where automation.webhook?.needsSync == true {
            await sync(automation.id)
        }
    }

    /// Server webhooks no automation on this device points to, so their prompt is not here.
    func orphans() async -> [RemoteWebhook] {
        guard isSubscriber(), let list = try? await backend.list() else { return [] }
        let known = Set(store.automations.compactMap { $0.webhook?.id })
        return list.webhooks.filter { !known.contains($0.id) }
    }

    /// The old URL cannot be shown again, so taking a webhook over gives it a new one.
    func adopt(_ orphan: RemoteWebhook) async -> SenkoAutomation? {
        guard isSubscriber(), begin() else { return nil }
        defer { working = false }
        do {
            guard let url = try await backend.regenerate(orphan.id).url else { throw WebhookError.server(200) }
            var automation = SenkoAutomation(name: orphan.name)
            automation.enabled = orphan.enabled
            automation.webhook = .init(id: orphan.id, url: url)
            store.save(automation)
            await webhookSaved()
            return automation
        } catch {
            report(error)
            return nil
        }
    }

    /// Deletes a webhook that has no automation here.
    func remove(_ orphan: RemoteWebhook) async -> Bool {
        guard begin() else { return false }
        defer { working = false }
        return await removeFromServer(orphan.id)
    }

    /// Asked once a webhook exists, when the question has an obvious reason.
    static func enableNotifications() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        PushRegistration.shared.refresh()
    }

    private func begin() -> Bool {
        guard !working else { return false }
        working = true
        message = nil
        return true
    }

    /// The server creates it switched on, so one for an automation that is off still needs the change sent.
    private func newWebhook(for automation: SenkoAutomation) async throws -> SenkoAutomation.Webhook {
        let remote = try await backend.create(name: Self.serverName(automation.name))
        guard let url = remote.url else { throw WebhookError.server(201) }
        return .init(id: remote.id, url: url, needsSync: !automation.enabled)
    }

    private func sync(_ id: String) async {
        guard isSubscriber(), let sent = store.automation(id: id), let webhook = sent.webhook,
              webhook.needsSync else { return }
        do {
            _ = try await backend.update(webhook.id, name: Self.serverName(sent.name), enabled: sent.enabled)
        } catch {
            return
        }
        // Changed again while the request was out: the mark stays for the next try.
        guard var current = store.automation(id: id), current.webhook?.id == webhook.id,
              current.name == sent.name, current.enabled == sent.enabled else { return }
        current.webhook?.needsSync = false
        store.save(current)
    }

    private func removeFromServer(_ id: String) async -> Bool {
        do {
            try await backend.delete(id)
            return true
        } catch WebhookError.notFound {
            return true
        } catch {
            report(error)
            return false
        }
    }

    private func report(_ error: Error) {
        guard !(error is CancellationError) else { return }
        message = explanation(error as? WebhookError ?? .offline)
    }

    private func explanation(_ error: WebhookError) -> String {
        switch error {
        case .subscriptionRequired: AppLocalized("Webhooks need a Senko subscription.")
        case .limitReached: AppLocalized("You can have up to 10 webhooks.")
        case .offline, .signedOut: AppLocalized("Connect to the internet to change a webhook.")
        case .notFound, .eventGone, .server: AppLocalized("That did not work. Try again.")
        }
    }

    /// The server takes at most 80 characters.
    private static func serverName(_ name: String) -> String {
        String(String.UnicodeScalarView(name.unicodeScalars.prefix(80)))
    }
}
