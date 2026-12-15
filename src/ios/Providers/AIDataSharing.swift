import SwiftUI
import UIKit

enum AIDataSharingError: LocalizedError {
    case permissionRequired
    var errorDescription: String? {
        String(localized: "Senko needs your permission to send this to an AI service. Senko will ask again the next time you open the app.")
    }
}

/// One device-local permission covering every cloud AI recipient described in
/// `AIDataSharingView`. On-device models and the system voice never require it.
/// Once allowed it stays allowed; there is no in-app way to withdraw it.
/// Bump `version` when the disclosed data or recipients change materially, so
/// earlier permission no longer applies.
@MainActor
final class AIDataSharingConsent: ObservableObject {
    static let shared = AIDataSharingConsent()
    nonisolated static let key = "senko.aiDataSharingConsentVersion"
    nonisolated static let version = 1

    @Published private(set) var accepted: Bool
    private let defaults: UserDefaults
    private var waiters: [CheckedContinuation<Bool, Never>] = []
    /// Fallback and retry loops must not ask again after Not now; the next launch asks again.
    private var declinedThisLaunch = false
    private weak var prompt: UIViewController?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        accepted = defaults.integer(forKey: Self.key) == Self.version
    }

    /// The permission sheet is up and a request is waiting for the answer.
    var isAsking: Bool { !waiters.isEmpty }

    func allow() { record(true) }

    /// Not now: blocks requests until the next launch. Has no effect once allowed.
    func decline() {
        guard !accepted else { return }
        record(false)
    }

    /// Returns when sharing is allowed. Asks once if the app is in the foreground;
    /// background work without permission fails instead of waiting for an invisible prompt.
    func requirePermission() async throws {
        if accepted { return }
        guard !declinedThisLaunch, UIApplication.shared.applicationState == .active else {
            throw AIDataSharingError.permissionRequired
        }
        let allowed = await withCheckedContinuation { waiters.append($0); presentIfNeeded() }
        guard allowed else { throw AIDataSharingError.permissionRequired }
    }

    /// Always reads the shared instance: providers are not main-actor isolated.
    nonisolated static func require() async throws {
        try await shared.requirePermission()
    }

    /// The system voice uses Apple's speech services, so only other voice providers ask.
    nonisolated static func require(forVoice provider: Any) async throws {
        if provider is SystemVoiceProvider { return }
        try await require()
    }

    private func record(_ allowed: Bool) {
        accepted = allowed
        declinedThisLaunch = !allowed
        if allowed { defaults.set(Self.version, forKey: Self.key) }
        if let prompt { self.prompt = nil; prompt.dismiss(animated: true) }
        let pending = waiters
        waiters.removeAll()
        pending.forEach { $0.resume(returning: allowed) }
    }

    /// Presented over whatever is on screen, including other sheets.
    private func presentIfNeeded() {
        guard prompt == nil else { return }
        guard let top = Self.topViewController() else { decline(); return }
        let host = UIHostingController(rootView: AIDataSharingView(mode: .consent))
        // A swipe-down is the same choice as Not now.
        let delegate = PromptDismissal { [weak self] in self?.decline() }
        host.presentationController?.delegate = delegate
        objc_setAssociatedObject(host, &PromptDismissal.key, delegate, .OBJC_ASSOCIATION_RETAIN)
        prompt = host
        top.present(host, animated: true)
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow)
        guard var top = window?.rootViewController else { return nil }
        while let presented = top.presentedViewController, !presented.isBeingDismissed { top = presented }
        return top
    }
}

private final class PromptDismissal: NSObject, UIAdaptivePresentationControllerDelegate {
    nonisolated(unsafe) static var key: UInt8 = 0
    let onDismiss: () -> Void
    init(onDismiss: @escaping () -> Void) { self.onDismiss = onDismiss }
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) { onDismiss() }
}

/// Describes what is sent and to whom. In `.consent` mode it asks before the first
/// cloud AI request; in `.info` mode (Settings) it shows the disclosure and the current choice.
struct AIDataSharingView: View {
    enum Mode { case info, consent }
    var mode: Mode = .info
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var consent = AIDataSharingConsent.shared

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Image(systemName: "key")
                        .senkoIcon(SenkoIconSize.display).foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
                    Text(mode == .consent ? "Allow Senko to share data with AI services?" : "About your data")
                        .senkoType(.display)
                    VStack(alignment: .leading, spacing: SenkoSpace.s12) {
                        Text("What may be sent").senkoType(.headline)
                        Label("Your messages and relevant chat history", systemImage: "text.bubble")
                        Label("Images and file content used for your task", systemImage: "paperclip")
                        Label("Tool results, including contacts, calendar, location or health information when included in your task", systemImage: "iphone")
                        Label("Audio for transcription and text for spoken replies, when you use voice features", systemImage: "waveform")
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Who receives it").senkoType(.headline)
                        Text("When you use Senko AI, the content needed for your request goes to Senko servers and the services used for that feature: Sakana AI for AI responses, ElevenLabs for voice, and Typesafe AI for connected tool requests. Managed image features may also use OpenAI when enabled.")
                        Text("When you connect your own AI provider, your requests go to that provider. Connected tools and services receive the information needed for the tasks you ask them to perform. Their privacy policies apply.")
                        Text("On-device models process your conversation on your device and don’t need this permission. Separately selected online tools, image and voice services may still send data to their own providers.")
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Why it is used").senkoType(.headline)
                        Text("This content is used to generate responses and carry out your requests. Nothing is sent to these services until you allow it. Once you allow it, this permission stays on.")
                    }
                    Link("Read Senko’s privacy policy", destination: URL(string: "https://senko.computer/policy")!)
                    if mode == .info { status }
                }.senkoType(.headline, plain: true).padding(SenkoSpace.s24)
            }
            .background(SenkoColor.paper)
            .safeAreaInset(edge: .bottom) { if mode == .consent { choices } }
            .toolbar {
                if mode == .info {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
            }
        }
    }

    private var choices: some View {
        VStack(spacing: 8) {
            Button { consent.allow() } label: {
                Label("Continue", systemImage: "checkmark").frame(maxWidth: .infinity)
            }
            .buttonStyle(.senko(.primary))
            .accessibilityIdentifier("aiDataSharing.allow")
            Button { consent.decline() } label: {
                Label("Not now", systemImage: "xmark").frame(maxWidth: .infinity)
            }
            .buttonStyle(.senko(.secondary))
            .accessibilityIdentifier("aiDataSharing.notNow")
        }
        .padding(.horizontal, SenkoSpace.s24).padding(.vertical, SenkoSpace.s12)
        .background(SenkoColor.paper)
    }

    private var status: some View {
        Label(consent.accepted
              ? "You allowed sharing with AI services."
              : "Senko will ask for your permission before the first cloud AI request. On-device models keep working.",
              systemImage: consent.accepted ? "checkmark.circle" : "circle")
            .senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
            .accessibilityIdentifier("aiDataSharing.status")
    }
}
