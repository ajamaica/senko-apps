import Foundation
import UIKit
import UserNotifications

@MainActor
enum ShortcutNotification {
    static let categoryId = "SHORTCUT_TASK"
    private static var submission: Task<Void, Never>?
    private static var latestSubmission: UUID?
    private static let log = AppLogger(category: "ShortcutNotification")
    private static var enabled: Bool {
        UserDefaults.standard.object(forKey: "backgroundNotificationsEnabled") as? Bool ?? true
    }

    static func post(id: String, title: String, body: String, sessionId: String) {
        guard enabled else { return }
        let center = UNUserNotificationCenter.current()
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.categoryIdentifier = categoryId
        content.userInfo = ["sessionId": sessionId]
        content.sound = .default
        let badge = UIApplication.shared.applicationIconBadgeNumber + 1
        content.badge = NSNumber(value: badge)
        UIApplication.shared.applicationIconBadgeNumber = badge
        // Submit before returning to an intent that may release its system run.
        // This category has no actions; its registration need not delay delivery.
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil)) { error in
            if error != nil { Task { @MainActor in log.error("Shortcut notification submission failed id=\(id)") } }
        }
        let previous = submission
        let token = UUID()
        latestSubmission = token
        submission = Task { @MainActor in
            defer { if latestSubmission == token { submission = nil; latestSubmission = nil } }
            await previous?.value
            var categories = await center.notificationCategories()
            categories = Set(categories.filter { $0.identifier != categoryId })
            categories.insert(UNNotificationCategory(identifier: categoryId, actions: [], intentIdentifiers: []))
            center.setNotificationCategories(categories)
        }
    }

}

@MainActor
final class NotificationNavigationStore {
    static let shared = NotificationNavigationStore()
    private var pending: (id: String, created: Date)?
    private var lastHandled: Date?

    /// A suggestion tap the root view acts on once it is on screen (a cold launch gets here first).
    enum SuggestionAction: Equatable {
        case routineEditor(name: String, prompt: String)
        case home
    }
    private var pendingAction: (action: SuggestionAction, created: Date)?
    func setPendingAction(_ action: SuggestionAction) { pendingAction = (action, Date()) }
    func takePendingAction() -> SuggestionAction? {
        let value = pendingAction
        pendingAction = nil
        guard let value, Date().timeIntervalSince(value.created) < 30 else { return nil }
        return value.action
    }

    func setPending(_ sessionId: String) { pending = (sessionId, Date()) }
    func takePending() -> String? {
        let value = pending
        pending = nil
        guard let value, Date().timeIntervalSince(value.created) < 30 else { return nil }
        return value.id
    }
    func markHandled() { pending = nil; lastHandled = Date() }
    var handledRecently: Bool {
        guard let lastHandled else { return false }
        return Date().timeIntervalSince(lastHandled) < 10
    }
}

@MainActor
final class ShortcutNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ShortcutNotificationDelegate()
    func register() { UNUserNotificationCenter.current().delegate = self }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                           withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                           withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        let share = info[SharedContainerStore.notificationRouteKey] as? String == SharedContainerStore.shareRoute
        let sessionId = info["sessionId"] as? String
        let actionId = response.actionIdentifier
        nonisolated(unsafe) let routeInfo = info
        // A suggestion's handling ("Stop these" cancels what is queued) may run in a background launch: hold the
        // completion handler until it is done, so the app is not suspended halfway.
        // A webhook tap is held the same way while its event is fetched.
        let holdsCompletion = !share && (info["suggestion"] is String || WebhookRouter.isWebhook(userInfo: info))
        nonisolated(unsafe) let complete = completionHandler
        Task { @MainActor in
            if share {
                ShareCoordinator.shared.checkForPendingShare()
            } else if await SuggestionRouter.handle(userInfo: routeInfo, actionId: actionId) {
                // Handled before the sessionId branch: pick-up suggestions carry a sessionId too.
            } else if await WebhookRouter.handle(userInfo: routeInfo) {
                // The router opens the chat itself.
            } else if let sessionId {
                NotificationNavigationStore.shared.setPending(sessionId)
                NotificationCenter.default.post(name: Notification.Name("openSessionFromIntent"), object: nil, userInfo: ["sessionId": sessionId])
            }
            if holdsCompletion { complete() }
        }
        if !holdsCompletion { completionHandler() }
    }
}
