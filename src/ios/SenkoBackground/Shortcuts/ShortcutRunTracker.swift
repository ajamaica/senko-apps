import Foundation
import UserNotifications

/// Retains intent-entry diagnostics until completion or the next foreground scan.
/// All preference mutations stay on the main actor, including after store reads.
@MainActor
enum ShortcutRunTracker {
    private struct Entry: Codable, Equatable {
        let id: String
        let intent: String
        let sessionId: String
        let startedAt: Date
        let enhancedBackgroundEnabled: Bool
        let backgroundSpeakEnabled: Bool
        let eagerKeepAliveArmed: Bool
        let eagerKeepAliveSkippedReason: String?
    }

    private static let pendingKey = "shortcutDiag.pendingRuns.v1"
    private static let notifiedKey = "shortcutDiag.notifiedRuns.v1"
    private static let authorizationKey = "shortcutDiag.notificationAuthCache.v1"
    private static let notificationCategory = "SHORTCUT_KEEPALIVE_GUIDANCE"
    private static let log = AppLogger(category: "ShortcutRunTracker")
    private static var scanning = false
    private static var defaults: UserDefaults { .standard }

    static func logPerformEntry(intent: String, sessionId: String, eagerKeepAliveArmed: Bool,
                                eagerKeepAliveSkippedReason: String?) {
        let manager = BackgroundKeepAliveManager.shared
        let cached = defaults.string(forKey: authorizationKey) ?? "unknown"
        log.info("[ShortcutDiag] perform-entry intent=\(intent) session=\(sessionId.prefix(8)) enhancedBackgroundEnabled=\(manager.enhancedBackgroundEnabled) backgroundSpeakEnabled=\(manager.backgroundSpeakEnabled) enhancedBackgroundEffective=\(manager.enhancedBackgroundEffective) notificationAuth=\(cached) bkaIsActive=\(manager.isActive) activeSessions.count=\(SessionActivityTracker.shared.activeSessions.count) eagerKeepAliveArmed=\(eagerKeepAliveArmed) reason=\(eagerKeepAliveSkippedReason ?? "nil")")
        Task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            let value: String
            switch settings.authorizationStatus {
            case .notDetermined: value = "notDetermined"
            case .denied: value = "denied"
            case .authorized: value = "authorized"
            case .provisional: value = "provisional"
            case .ephemeral: value = "ephemeral"
            @unknown default: value = "unknown"
            }
            defaults.set(value, forKey: authorizationKey)
        }
    }

    static func markPending(intent: String, sessionId: String, eagerKeepAliveArmed: Bool,
                            eagerKeepAliveSkippedReason: String?) -> String {
        let manager = BackgroundKeepAliveManager.shared
        let entry = Entry(id: UUID().uuidString, intent: intent, sessionId: sessionId, startedAt: Date(),
            enhancedBackgroundEnabled: manager.enhancedBackgroundEnabled,
            backgroundSpeakEnabled: manager.backgroundSpeakEnabled,
            eagerKeepAliveArmed: eagerKeepAliveArmed, eagerKeepAliveSkippedReason: eagerKeepAliveSkippedReason)
        var pending = loadPending()
        pending[entry.id] = entry
        savePending(pending)
        log.info("[ShortcutDiag] pending intent=\(intent) session=\(sessionId.prefix(8)) record=\(entry.id)")
        return entry.id
    }

    static func markCompleted(recordId: String, reason: String) {
        var pending = loadPending()
        guard pending.removeValue(forKey: recordId) != nil else { return }
        savePending(pending)
        log.info("[ShortcutDiag] completed record=\(recordId) reason=\(reason)")
    }

    static func checkPendingOnForeground() async {
        guard !scanning else {
            log.info("[ShortcutDiag] foreground scan coalesced")
            return
        }
        scanning = true
        defer { scanning = false }
        // Only inspect the entries present at scan entry. New runs belong to a later
        // scan; every removal reloads preferences so actor interleaving preserves them.
        let snapshot = loadPending()
        for key in snapshot.keys.sorted() {
            guard let entry = snapshot[key] else { continue }
            if Date().timeIntervalSince(entry.startedAt) > 86_400 {
                if consume(key, entry) {
                    updateNotified(entry.id, insert: false)
                    recordDecision(entry.id, "expired")
                }
                continue
            }
            let completed = await hasAnswer(entry)
            guard loadPending()[key] == entry else {
                recordDecision(entry.id, "record-changed-after-store")
                continue
            }
            if completed {
                _ = consume(key, entry)
                recordDecision(entry.id, "answered")
                continue
            }
            if notified().contains(entry.id) {
                _ = consume(key, entry)
                recordDecision(entry.id, "already-notified")
                continue
            }
            let center = UNUserNotificationCenter.current()
            var categories: Set<UNNotificationCategory> = []
            let shouldNotify = notificationsEnabled
            if shouldNotify {
                categories = await center.notificationCategories()
            }
            // The read above can suspend too. A completed/replaced run must never
            // receive stale guidance, and no other run's pending state is overwritten.
            guard consume(key, entry) else {
                recordDecision(entry.id, "record-changed-after-categories")
                continue
            }
            updateNotified(entry.id, insert: true)
            guard shouldNotify && notificationsEnabled else {
                recordDecision(entry.id, "notifications-disabled")
                continue
            }
            categories = Set(categories.filter { $0.identifier != notificationCategory })
            categories.insert(UNNotificationCategory(identifier: notificationCategory, actions: [], intentIdentifiers: []))
            center.setNotificationCategories(categories)
            recordDecision(entry.id, "guidance-submitted")
            center.add(guidance(entry)) { error in
                if error != nil {
                    Task { @MainActor in recordDecision(entry.id, "guidance-failed") }
                }
            }
        }
    }

    private static func recordDecision(_ id: String, _ outcome: String) {
        log.info("[ShortcutDiag] scan record=\(id) outcome=\(outcome)")
    }

    private static var notificationsEnabled: Bool {
        defaults.object(forKey: "backgroundNotificationsEnabled") as? Bool ?? true
    }

    private static func hasAnswer(_ entry: Entry) async -> Bool {
        let id = entry.sessionId
        guard !id.isEmpty, !id.hasPrefix("intent-eager:"),
              !SessionActivityTracker.shared.activeSessions.contains(id) else { return false }
        let rows = await ChatStore.shared.loadMessages(sessionId: id)
        let cutoff = entry.startedAt.addingTimeInterval(-2)
        return rows.contains { row in
            guard row.role == .assistant, row.createdAt >= cutoff,
                  row.errorInfo == nil, !row.isInternalBridge else { return false }
            let text = row.parts.compactMap { part -> String? in
                if case .text(let value) = part { return value }
                return nil
            }.joined(separator: " ")
            return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    private static func guidance(_ entry: Entry) -> UNNotificationRequest {
        let enabled = entry.enhancedBackgroundEnabled && entry.backgroundSpeakEnabled
        let content = UNMutableNotificationContent()
        content.title = AppLocalized("Automation may not have completed")
        content.body = enabled
            ? AppLocalized("A Shortcut sent to Senko may not have finished. Open the session to check.")
            : AppLocalized("The Shortcut sent to Senko may not have finished running in the background. Turn on Background Keep-Alive in Settings so automations can complete reliably.")
        content.categoryIdentifier = notificationCategory
        content.sound = .default
        content.userInfo = ["sessionId": entry.sessionId,
                            "shortcutDiagCategory": enabled ? "keepAliveEnabledButStillOrphaned" : "keepAliveDisabled"]
        return UNNotificationRequest(identifier: "shortcutDiag-orphan-\(entry.id)", content: content, trigger: nil)
    }

    private static func loadPending() -> [String: Entry] {
        guard let data = defaults.data(forKey: pendingKey),
              let records = try? JSONDecoder().decode([String: Entry].self, from: data) else { return [:] }
        return records
    }

    private static func savePending(_ records: [String: Entry]) {
        if records.isEmpty {
            defaults.removeObject(forKey: pendingKey)
        } else if let data = try? JSONEncoder().encode(records) {
            defaults.set(data, forKey: pendingKey)
        }
    }

    private static func consume(_ key: String, _ entry: Entry) -> Bool {
        var current = loadPending()
        guard current[key] == entry else { return false }
        current.removeValue(forKey: key)
        savePending(current)
        return true
    }

    private static func notified() -> Set<String> {
        Set(defaults.stringArray(forKey: notifiedKey) ?? [])
    }

    private static func updateNotified(_ id: String, insert: Bool) {
        var ids = notified()
        if insert { ids.insert(id) } else { ids.remove(id) }
        if ids.isEmpty { defaults.removeObject(forKey: notifiedKey) }
        else { defaults.set(ids.sorted(), forKey: notifiedKey) }
    }
}
