import Combine
import Foundation
import UIKit
import UserNotifications

/// One row of a confirmation request.
struct PendingConfigItem: Identifiable, Equatable {
    let id: Int
    /// `set`, `append`, `remove`, `add` or `revert`.
    let verb: String
    let path: String
    let displayName: String
    let oldDisplay: String
    let newDisplay: String
    let risk: ConfigRisk
    var isApproved: Bool = true
}

/// A batch of changes waiting for the user, shown as one sheet.
struct PendingConfigChange: Identifiable, Equatable {
    let id: String
    let caption: String?
    var items: [PendingConfigItem]
}

enum ConfigConfirmationOutcome: Equatable {
    /// The user tapped Apply (or Reject All); one flag per row.
    case approved([Bool])
    /// The user tapped Cancel.
    case rejected
    /// Nobody answered in time.
    case timedOut
}

/// Global FIFO of confirmation requests. At most one is `pending` (on screen);
/// the rest wait in arrival order. Each request times out `timeout` seconds
/// after it was enqueued, whether or not it was ever shown.
@MainActor
final class ConfigConfirmationGate: ObservableObject {
    static let shared = ConfigConfirmationGate()

    /// 120 s in the app. Tests may shorten it to exercise the timeout path quickly.
    static var timeout: TimeInterval = 120
    static let notificationCategory = "CONFIG_CONFIRM_PENDING"

    /// The request on screen, if any.
    @Published private(set) var pending: PendingConfigChange?

    private struct Waiter {
        var change: PendingConfigChange
        let continuation: CheckedContinuation<ConfigConfirmationOutcome, Never>
        var timeoutTask: Task<Void, Never>?
        var notified = false
    }

    private var queue: [Waiter] = []
    private var backgroundObserver: NSObjectProtocol?

    private init() {
        backgroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.nudgeIfBackgrounded() }
        }
    }

    static var notificationTitle: String { AppLocalized("⚙️ Config change awaiting approval") }

    static func reviewSummaryBody(count: Int) -> String {
        AppLocalized("\(count) changes need your review — open Senko to approve or reject.")
    }

    /// Queues `items` and waits for the user's answer or the timeout.
    func request(caption: String?, items: [PendingConfigItem]) async -> ConfigConfirmationOutcome {
        let id = UUID().uuidString
        let change = PendingConfigChange(id: id, caption: caption, items: items)
        return await withCheckedContinuation { continuation in
            var waiter = Waiter(change: change, continuation: continuation)
            waiter.timeoutTask = Task { [weak self] in
                // Continuous clock: the timeout is wall-clock and keeps running through device sleep.
                try? await Task.sleep(for: .seconds(Self.timeout), tolerance: .seconds(1), clock: .continuous)
                guard !Task.isCancelled else { return }
                self?.resolve(id: id, .timedOut)
            }
            queue.append(waiter)
            showFrontIfNeeded()
        }
    }

    /// Apply with the given per-row toggles. Ignored when nothing is on screen.
    func userApprove(items: [PendingConfigItem]) {
        guard let id = pending?.id else { return }
        resolve(id: id, .approved(items.map(\.isApproved)))
    }

    /// Cancel. Ignored when nothing is on screen.
    func userReject() {
        guard let id = pending?.id else { return }
        resolve(id: id, .rejected)
    }

    private func resolve(id: String, _ outcome: ConfigConfirmationOutcome) {
        guard let index = queue.firstIndex(where: { $0.change.id == id }) else { return }
        let waiter = queue.remove(at: index)
        waiter.timeoutTask?.cancel()
        if pending?.id == id { pending = nil }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["config-confirm-\(id)"])
        waiter.continuation.resume(returning: outcome)
        showFrontIfNeeded()
    }

    private func showFrontIfNeeded() {
        guard pending == nil, let front = queue.first else { return }
        pending = front.change
        nudgeIfBackgrounded()
    }

    /// Posts one local notification per request when it is on screen while the app is not active.
    private func nudgeIfBackgrounded() {
        guard let front = queue.first, pending?.id == front.change.id, !front.notified,
              UIApplication.shared.applicationState != .active,
              UserDefaults.standard.object(forKey: "backgroundNotificationsEnabled") as? Bool ?? true
        else { return }
        queue[0].notified = true

        let content = UNMutableNotificationContent()
        content.title = Self.notificationTitle
        if let caption = front.change.caption, !caption.isEmpty {
            content.body = caption
        } else {
            content.body = Self.reviewSummaryBody(count: front.change.items.count)
        }
        content.sound = .default
        content.categoryIdentifier = Self.notificationCategory
        content.userInfo = ["configConfirmId": front.change.id]
        content.badge = NSNumber(value: UIApplication.shared.applicationIconBadgeNumber + 1)
        let request = UNNotificationRequest(identifier: "config-confirm-\(front.change.id)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { _ in }
    }
}
