import SwiftUI
import UIKit
import UserNotifications

extension EnvironmentValues {
    /// Closes the whole sheet that holds the editor, so a chat opened from inside it can be seen.
    @Entry var closeSettings: DismissAction?
}

/// The automation editor's webhook part: the switch, the URL and the events that arrived.
struct WebhookSection: View {
    let model: WebhookEditorModel
    /// The store's copy, nil until the first save.
    let automation: SenkoAutomation?
    let subscribed: Bool
    @Binding var isOn: Bool

    @Environment(\.closeSettings) private var closeSettings
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var notificationsOff = false
    @State private var copied = false
    @State private var confirmRegenerate = false
    @State private var showPlans = false

    private static let shownEvents = 10
    /// Made up, and only ever shown blurred: nothing is created for someone without a subscription.
    private static let placeholderURL = "https://api.senko.computer/hooks/Zk4t9QmX2vLr8aPwN3yB"

    private var webhook: SenkoAutomation.Webhook? { automation?.webhook }

    var body: some View {
        Section {
            // On one row: a modifier on the Section would be repeated on every row.
            Toggle("Run from a webhook", isOn: $isOn)
                .disabled(model.working)
                .task { await readNotificationStatus() }
                .onChange(of: scenePhase) { _, phase in if phase == .active { Task { await readNotificationStatus() } } }
                .onChange(of: webhook?.id) { Task { await readNotificationStatus() } }
            if isOn {
                if !subscribed {
                    teaser
                } else if let webhook {
                    urlRows(webhook)
                } else {
                    note(AppLocalized("Save to get this automation's URL."))
                }
                if notificationsOff, subscribed { notificationRows }
            }
            if let message = model.message {
                Label(message, systemImage: "exclamationmark.circle")
                    .senkoType(.footnote).foregroundStyle(SenkoColor.error)
            }
        }
        .listRowBackground(SenkoColor.surface)

        if isOn, subscribed, webhook != nil, !model.events.isEmpty {
            Section {
                ForEach(model.events.prefix(Self.shownEvents)) { eventRow($0) }
                if model.events.count > Self.shownEvents {
                    note(AppLocalized("\(model.events.count - Self.shownEvents) more events"))
                }
            } header: {
                Text("Recent events")
            }
            .listRowBackground(SenkoColor.surface)
        }
    }

    @ViewBuilder private var teaser: some View {
        Text(verbatim: Self.placeholderURL)
            .senkoMono(.footnote).lineLimit(1)
            .blur(radius: SenkoSpace.s6)
            .accessibilityHidden(true)
        note(AppLocalized("Webhooks need a Senko subscription."))
        Button { showPlans = true } label: {
            Label {
                Text(AppLocalized("See Senko plans"))
            } icon: {
                SenkoMark.image(size: .inline)
            }
        }
        .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
        .labelStyle(SenkoActionLabelStyle())
        .sheet(isPresented: $showPlans, onDismiss: { Task { await SenkoPurchases.shared.load() } }) {
            SenkoSubscriptionSheet()
        }
    }

    @ViewBuilder private func urlRows(_ webhook: SenkoAutomation.Webhook) -> some View {
        if let url = model.shownURL(of: webhook) {
            Text(verbatim: url)
                .senkoMono(.footnote).lineLimit(1).truncationMode(.middle)
                .accessibilityLabel(Text(AppLocalized("Webhook URL")))
                .accessibilityValue(Text(verbatim: url))
            Button { copy(url) } label: {
                SenkoSettingsRowLabel(title: copied ? "Copied" : "Copy URL", symbol: copied ? "checkmark" : "doc.on.doc")
            }
        }
        Button { confirmRegenerate = true } label: {
            SenkoSettingsRowLabel(title: "Regenerate URL", symbol: "arrow.triangle.2.circlepath")
        }
        .disabled(model.working)
        .confirmationDialog("Regenerate this URL?", isPresented: $confirmRegenerate, titleVisibility: .visible) {
            Button(role: .destructive) {
                guard let automation else { return }
                Task { _ = await model.regenerate(automation) }
            } label: {
                Label("Regenerate URL", systemImage: "arrow.triangle.2.circlepath")
            }
        } message: {
            Text("The current URL will stop working. Services that use it must be updated.")
        }
    }

    @ViewBuilder private var notificationRows: some View {
        note(AppLocalized("Notifications are off, so events will only appear here."))
        Button {
            if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
        } label: {
            SenkoSettingsRowLabel(title: "Open Settings", symbol: "gear")
        }
    }

    private func eventRow(_ event: WebhookEvent) -> some View {
        let opened = WebhookOpenedStore.shared.sessionId(for: event.id) != nil
        return Button { open(event) } label: {
            SenkoSettingsRowLabel(verbatim: event.receivedAt.formatted(date: .abbreviated, time: .shortened),
                                  detail: opened ? AppLocalized("Opened chat") : AppLocalized("webhook_event_unopened"),
                                  symbol: opened ? "bubble" : "bell.badge")
        }
    }

    private func open(_ event: WebhookEvent) {
        guard let webhookId = webhook?.id else { return }
        let close = closeSettings
        close?()
        Task { @MainActor in
            // A notice raised while the sheet is still closing is not presented.
            if close != nil { try? await Task.sleep(for: .milliseconds(600)) }
            await WebhookRouter.start(eventId: event.id, webhookId: webhookId)
        }
    }

    private func copy(_ url: String) {
        UIPasteboard.general.string = url
        copied = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func readNotificationStatus() async {
        notificationsOff = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
    }
}
