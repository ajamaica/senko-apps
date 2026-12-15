import Foundation
import UserNotifications

/// `apple-notification`: list, schedule and cancel local notifications.
enum NotificationTool {
    static let name = "apple-notification"

    static let help = """
        apple-notification - Manage local notifications

        USAGE:
          apple-notification <command> [options]

        COMMANDS:
          pending     List pending (scheduled) notifications
          delivered   List delivered notifications
          settings    Get notification authorization status and settings
          schedule    Schedule a local notification
          cancel      Cancel pending notification(s)

        OPTIONS:
          --help, -h          Print this help and exit with status 0; runs nothing else
          --compact           Print the JSON on one line, not indented with sorted keys
          -q, --quiet         Print only "data" ({} if none); on failure only "error"
          --title <text>      Notification title (for schedule)
          --body <text>       Notification body (for schedule)
          --after <seconds>   Schedule after N seconds (for schedule)
          --at <time>         Schedule at ISO time (for schedule)
          --id <identifier>   Notification identifier (for cancel)
          --all               Cancel all pending notifications
          --repeat            Repeat the notification (for schedule).
                              With --at: fires daily at that time-of-day.
                              With --after: repeats every N seconds (min 60).
          --action <spec>     Interactive buttons, "Label:id" pairs separated by
                              commas, e.g. --action "Continue:continue,Stop:stop".
                              Tapping one launches the app with that action id.

        EXAMPLES:
          apple-notification settings
          apple-notification pending
          apple-notification schedule --title "Reminder" --body "Check task" --after 300
          apple-notification schedule --title "Meeting" --body "Standup" --at 2024-01-15T09:00:00
          # Every day at 09:00:
          apple-notification schedule --title "Standup" --body "Daily sync" \\
              --at 2026-08-03T09:00:00 --repeat
          # With interactive buttons:
          apple-notification schedule --title "Task done" --body "Continue?" --after 60 \\
              --action "Continue:continue,Stop:stop"
          apple-notification cancel --id my-reminder
          apple-notification cancel --all

        """

    private static var center: UNUserNotificationCenter { .current() }

    static func run(_ call: NativeToolCall) -> Int32 {
        if call.wantsHelp { return call.help(help) }
        guard let command = call.subcommand else {
            _ = call.help(help)
            return call.usage("unknown", "No command specified. Use --help for usage.")
        }
        switch command {
        case "pending": return pending(call)
        case "delivered": return delivered(call)
        case "settings": return settings(call)
        case "schedule": return schedule(call)
        case "cancel": return cancel(call)
        default:
            _ = call.help(help)
            return call.usage(command, "Unknown command '\(command)'. Valid commands: schedule, pending, delivered, cancel, settings. Use --help for details.")
        }
    }

    /// Calls a completion-handler API and waits up to `seconds` (not cancellable) for its value.
    private static func waitFor<T>(seconds: Double = 5, _ start: (@escaping (T) -> Void) -> Void) -> T? {
        var value: T?
        let done = DispatchSemaphore(value: 0)
        start { value = $0; done.signal() }
        _ = done.wait(timeout: .now() + seconds)
        return value
    }

    // MARK: - Reading

    private static func authorizationName(_ status: UNAuthorizationStatus) -> String {
        switch status {
        case .authorized: "authorized"
        case .denied: "denied"
        case .notDetermined: "not_determined"
        case .provisional: "provisional"
        case .ephemeral: "ephemeral"
        @unknown default: "unknown"
        }
    }

    private static func describe(_ request: UNNotificationRequest) -> [String: Any] {
        let content = request.content
        var data: [String: Any] = [
            "id": request.identifier,
            "title": content.title,
            "body": content.body,
            "subtitle": content.subtitle,
        ]
        if !content.userInfo.isEmpty { data["user_info"] = content.userInfo }
        // Present only when the notification has interactive actions.
        if !content.categoryIdentifier.isEmpty { data["category"] = content.categoryIdentifier }

        if let trigger = request.trigger as? UNTimeIntervalNotificationTrigger {
            data["trigger_type"] = "time_interval"
            data["trigger_interval_sec"] = trigger.timeInterval
            data["trigger_repeats"] = trigger.repeats
            if let next = trigger.nextTriggerDate() { data["next_trigger_date"] = NativeTool.format(next) }
        } else if let trigger = request.trigger as? UNCalendarNotificationTrigger {
            data["trigger_type"] = "calendar"
            data["trigger_repeats"] = trigger.repeats
            if let next = trigger.nextTriggerDate() { data["next_trigger_date"] = NativeTool.format(next) }
        }
        return data
    }

    private static func settings(_ call: NativeToolCall) -> Int32 {
        guard let settings: UNNotificationSettings = waitFor({ center.getNotificationSettings(completionHandler: $0) }) else {
            return call.fail("settings", .notAvailable, "Failed to get notification settings", exit: NativeTool.Exit.notAvailable)
        }
        return call.ok("settings", [
            "authorization_status": authorizationName(settings.authorizationStatus),
            // Numbers (1/0), not bools: the original printed these comparisons as ints.
            "sound_enabled": settings.soundSetting == .enabled ? 1 : 0,
            "badge_enabled": settings.badgeSetting == .enabled ? 1 : 0,
            "alert_enabled": settings.alertSetting == .enabled ? 1 : 0,
            "lock_screen_enabled": settings.lockScreenSetting == .enabled ? 1 : 0,
            "notification_center_enabled": settings.notificationCenterSetting == .enabled ? 1 : 0,
            "critical_alert_enabled": settings.criticalAlertSetting == .enabled ? 1 : 0,
        ])
    }

    private static func pending(_ call: NativeToolCall) -> Int32 {
        let requests: [UNNotificationRequest] = waitFor({ center.getPendingNotificationRequests(completionHandler: $0) }) ?? []
        // Senko's own suggestions are not the person's reminders.
        let items = requests.filter { !$0.identifier.hasPrefix(SuggestionDeliveries.idPrefix) }.map(describe)
        return call.ok("pending", ["notifications": items, "count": items.count])
    }

    private static func delivered(_ call: NativeToolCall) -> Int32 {
        let notifications: [UNNotification] = waitFor({ center.getDeliveredNotifications(completionHandler: $0) }) ?? []
        let items = notifications.map { notification -> [String: Any] in
            var data = describe(notification.request)
            data["date"] = NativeTool.format(notification.date)
            return data
        }
        return call.ok("delivered", ["notifications": items, "count": items.count])
    }

    // MARK: - Scheduling

    /// Serializes authorization requests so two commands can't race the system dialog.
    private static let authQueue = DispatchQueue(label: "com.usesenko.notification.auth")

    private static func schedule(_ call: NativeToolCall) -> Int32 {
        guard let title = call.value("--title"), let body = call.value("--body") else {
            _ = call.help(help)
            return call.usage("schedule", "--title and --body are required.")
        }
        let afterText = call.value("--after")
        let atText = call.value("--at")
        guard afterText != nil || atText != nil else {
            _ = call.help(help)
            return call.usage("schedule", "Specify --after <seconds> or --at <time>.")
        }

        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default

        let repeats = call.has("--repeat")
        let trigger: UNNotificationTrigger
        let description: String
        if let afterText {
            var interval = (afterText as NSString).doubleValue
            if interval <= 0 { interval = 1 }
            // iOS throws (an ObjC exception) for repeating intervals under 60s.
            if repeats && interval < 60 {
                return call.usage("schedule", "--repeat with --after requires at least 60 seconds "
                    + "(iOS rejects shorter repeating intervals). "
                    + "Use --at with --repeat for daily-style repeats.")
            }
            trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: repeats)
            description = String(format: "in %.0f seconds%@", interval, repeats ? ", repeating" : "")
        } else {
            guard let date = NativeTool.parseDate(atText) else {
                _ = call.help(help)
                return call.usage("schedule", "Could not parse --at date. Use ISO 8601 format.")
            }
            // A repeating calendar trigger repeats over the components it is given,
            // so a daily repeat must match on time of day only.
            let units: Set<Calendar.Component> = repeats
                ? [.hour, .minute, .second]
                : [.year, .month, .day, .hour, .minute, .second]
            let components = Calendar.current.dateComponents(units, from: date)
            trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: repeats)
            description = repeats
                ? String(format: "daily at %02ld:%02ld", components.hour ?? 0, components.minute ?? 0)
                : "at \(NativeTool.format(date))"
        }

        // Buttons live on a category registered with the center; one category per
        // distinct action set, reused by identical specs.
        var actionInfo: [[String: String]] = []
        if let spec = call.value("--action"), !spec.isEmpty {
            var actions: [UNNotificationAction] = []
            for raw in spec.components(separatedBy: ",") {
                let token = raw.trimmingCharacters(in: .whitespaces)
                if token.isEmpty { continue }
                // Split on the last colon so a label may contain one.
                let separator = token.range(of: ":", options: .backwards)
                let label = (separator.map { String(token[..<$0.lowerBound]) } ?? token).trimmingCharacters(in: .whitespaces)
                let id = (separator.map { String(token[$0.upperBound...]) } ?? token).trimmingCharacters(in: .whitespaces)
                if label.isEmpty || id.isEmpty {
                    return call.usage("schedule", "Invalid --action entry '\(token)'. Expected \"Label:id\" pairs, "
                        + "comma-separated (e.g. \"Continue:continue,Stop:stop\").")
                }
                actions.append(UNNotificationAction(identifier: id, title: label, options: .foreground))
                actionInfo.append(["id": id, "label": label])
            }
            if actions.isEmpty {
                return call.usage("schedule", "--action was given but no valid entries were parsed. "
                    + "Expected \"Label:id\" pairs, comma-separated.")
            }
            let categoryId = "senko.cli." + actionInfo.map { $0["id"]! }.joined(separator: ".")
            let category = UNNotificationCategory(identifier: categoryId, actions: actions, intentIdentifiers: [], options: [])
            // Merge, so categories registered elsewhere in the app survive.
            let existing: Set<UNNotificationCategory> = waitFor({ center.getNotificationCategories(completionHandler: $0) }) ?? []
            var merged = existing.filter { $0.identifier != categoryId }
            merged.insert(category)
            center.setNotificationCategories(merged)
            content.categoryIdentifier = categoryId
        }

        let identifier = UUID().uuidString
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)

        var granted = false
        authQueue.sync {
            granted = waitFor(seconds: 30) { done in
                center.requestAuthorization(options: [.alert, .sound, .badge]) { ok, _ in done(ok) }
            } ?? false
        }
        guard granted else {
            return call.fail("schedule", .authorizationDenied, "Notification permission not granted. "
                + "To grant access, open Settings > Notifications > Senko "
                + "and enable notifications.", exit: NativeTool.Exit.authDenied)
        }

        let addError: Error?? = waitFor { done in center.add(request) { done($0) } }
        if let error = addError ?? nil {
            return call.fail("schedule", .internalError, error.localizedDescription)
        }

        var data: [String: Any] = ["id": identifier, "title": title, "body": body, "scheduled": description]
        if repeats { data["repeats"] = true }
        if !actionInfo.isEmpty { data["actions"] = actionInfo }
        return call.ok("schedule", data)
    }

    private static func cancel(_ call: NativeToolCall) -> Int32 {
        let cancelAll = call.has("--all")
        let identifier = call.value("--id")
        if cancelAll {
            // Everything except Senko's suggestions, which the suggestion scheduler owns.
            let requests: [UNNotificationRequest] = waitFor({ center.getPendingNotificationRequests(completionHandler: $0) }) ?? []
            let ids = requests.map(\.identifier).filter { !$0.hasPrefix(SuggestionDeliveries.idPrefix) }
            center.removePendingNotificationRequests(withIdentifiers: ids)
            return call.ok("cancel", ["cancelled": "all"])
        }
        guard let identifier else {
            _ = call.help(help)
            return call.usage("cancel", "Specify --id <identifier> or --all.")
        }
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        return call.ok("cancel", ["cancelled": identifier])
    }
}
