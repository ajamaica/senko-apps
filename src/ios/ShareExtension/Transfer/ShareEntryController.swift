import UIKit
import UserNotifications
import os

/// The Senko icon in the share sheet, and the base of its rows ("Open in Senko", "Ask Senko", "Save to
/// Senko Files"): the items are staged for the app, the app opens, and the sheet closes.
@MainActor
class ShareViewController: UIViewController {
    /// Which row this is; nil is the Senko icon, whose items go to a chat's composer.
    var shareAction: PendingShare.Action? { nil }
    /// False for a row that shows something first and calls `handOff` itself.
    var handsOffOnLoad: Bool { true }

    private var hasAppeared = false
    private var readyToFinish = false
    private var completed = false
    private let log = Logger(subsystem: "com.usesenko.app", category: "ShareEntry")

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        if handsOffOnLoad { Task { @MainActor in await handOff() } }
    }

    /// Stages the shared items (after `leading`, a row's own), opens Senko, and ends the extension.
    func handOff(leading: [PendingShare.Item] = []) async {
        let collector = ShareViewModel(mode: shareAction == .open ? .open : .chat)
        await collector.processExtensionItems(extensionContext?.inputItems as? [NSExtensionItem] ?? [])
        let saved = collector.save(action: shareAction, leading: leading)
        log.info("Share processing finished; saved: \(saved, privacy: .public)")
        let opened = await openContainingApplication()
        if saved && !opened { await deliverFallback() }
        finish()
    }

    /// Ends the extension once its view has appeared (ending sooner leaves the sheet up).
    func finish() {
        readyToFinish = true
        finishExtensionIfReady()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        hasAppeared = true
        finishExtensionIfReady()
    }

    private func finishExtensionIfReady() {
        guard readyToFinish, !completed, hasAppeared else { return }
        completed = true
        extensionContext?.completeRequest(returningItems: nil)
    }

    private func openContainingApplication() async -> Bool {
        guard let url = URL(string: "senko://share") else { return false }
        var candidate: UIResponder? = self
        while let responder = candidate {
            if let application = responder as? UIApplication {
                let selector = NSSelectorFromString("openURL:options:completionHandler:")
                guard application.responds(to: selector), let implementation = application.method(for: selector) else { return false }
                typealias Completion = @convention(block) (Bool) -> Void
                typealias Open = @convention(c) (AnyObject, Selector, NSURL, NSDictionary, Completion) -> Void
                let invoke = unsafeBitCast(implementation, to: Open.self)
                return await withCheckedContinuation { continuation in
                    let attempt = ShareOpenCompletion(continuation)
                    let callback: Completion = { opened in Task { @MainActor in attempt.finish(opened) } }
                    invoke(application, selector, url as NSURL, [:] as NSDictionary, callback)
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(2))
                        attempt.finish(false)
                    }
                }
            }
            candidate = responder.next
        }
        return false
    }

    private func deliverFallback() async {
        guard SharedContainerStore.loadPendingShare() != nil else { return }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional,
              SharedContainerStore.loadPendingShare() != nil else { return }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Your share is ready in Senko")
        content.body = String(localized: "Open Senko to add it to a chat.")
        content.userInfo = [SharedContainerStore.notificationRouteKey: SharedContainerStore.shareRoute]
        let request = UNNotificationRequest(identifier: SharedContainerStore.openAppFallbackNotificationID, content: content, trigger: nil)
        do { try await center.add(request) }
        catch { log.error("Share notification could not be delivered: \(error.localizedDescription, privacy: .public)") }
    }
}

@MainActor
private final class ShareOpenCompletion {
    private var continuation: CheckedContinuation<Bool, Never>?
    init(_ continuation: CheckedContinuation<Bool, Never>) { self.continuation = continuation }
    func finish(_ opened: Bool) {
        guard let pending = continuation else { return }
        continuation = nil
        pending.resume(returning: opened)
    }
}
