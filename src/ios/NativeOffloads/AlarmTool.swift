import Foundation

/// `apple-alarm`: alarms and countdown timers through AlarmKit
/// (`AlarmOffloadBridge`, which the Alarms views use too).
enum AlarmTool {
    static let name = "apple-alarm"

    static let help = """
        apple-alarm - Set alarms and timers on iOS (AlarmKit, iOS 26+)

        USAGE:
          apple-alarm <command> [options]

        COMMANDS:
          set         Set an alarm for a specific time
          timer       Set a countdown timer
          list        List pending alarms and timers
          cancel      Cancel a pending alarm or timer

        OPTIONS FOR EVERY COMMAND:
          --help, -h           Print this help and exit with status 0; runs nothing else
          --compact            Print the JSON on one line, not indented with sorted keys
          -q, --quiet          Print only "data" ({} if none); on failure only "error"

        SET OPTIONS:
          --time <HH:MM|ISO>   Alarm time (required)
          --label <text>       Alarm label
          --repeat <mode>      Repeat: none, daily, weekdays (default: none)

        TIMER OPTIONS:
          --duration <value>   Duration in seconds or shorthand (e.g. 5m, 1h) (required)
          --label <text>       Timer label

        CANCEL OPTIONS:
          --id <identifier>    Alarm/timer ID to cancel (required unless --all)
          --all                Cancel all pending alarms and timers

        EXAMPLES:
          apple-alarm set --time 07:30 --label "Wake up" --repeat daily
          apple-alarm set --time 2026-02-25T14:00
          apple-alarm timer --duration 5m --label "Tea"
          apple-alarm timer --duration 300
          apple-alarm list
          apple-alarm cancel --id <alarm-id>
          apple-alarm cancel --all

        DEEP LINK:
          senko://views/alarm              Open the alarm management page in Senko

        """

    private static let viewURL = "senko://views/alarm"

    static func run(_ call: NativeToolCall) -> Int32 {
        if call.wantsHelp { return call.help(help) }
        guard let command = call.subcommand else {
            _ = call.help(help)
            return call.usage("unknown", "No command specified. Use --help for usage.")
        }
        #if canImport(AlarmKit) && !targetEnvironment(macCatalyst)
        switch command {
        case "set": return set(call)
        case "timer": return timer(call)
        case "list": return list(call)
        case "cancel": return cancel(call)
        default: break
        }
        #else
        if ["set", "timer", "list", "cancel"].contains(command) {
            return call.fail(command, .notAvailable, "apple-alarm requires iOS 26.0 or later. Please upgrade your iOS version.",
                             exit: NativeTool.Exit.notAvailable)
        }
        #endif
        _ = call.help(help)
        return call.usage(command, "Unknown command '\(command)'. Valid commands: set, timer, list, cancel. Use --help for details.")
    }

    // MARK: - Parsing

    /// Plain seconds, or shorthand such as "5m", "1h", "1h30m". 0 when invalid.
    static func parseDuration(_ text: String) -> TimeInterval {
        let scanner = Scanner(string: text)
        if let seconds = scanner.scanDouble(), scanner.isAtEnd { return seconds }

        let regex = try! NSRegularExpression(pattern: "(\\d+)([hms])")
        let string = text as NSString
        var total: TimeInterval = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: string.length)) {
            let amount = (string.substring(with: match.range(at: 1)) as NSString).integerValue
            switch string.substring(with: match.range(at: 2)) {
            // In floating point: a long digit run saturates `amount` at Int.max,
            // and Int multiplication would overflow and trap.
            case "h": total += TimeInterval(amount) * 3600
            case "m": total += TimeInterval(amount) * 60
            case "s": total += TimeInterval(amount)
            default: break
            }
        }
        return total > 0 ? total : 0
    }

    /// `HH:MM` today (tomorrow when already past), else any `NativeTool.parseDate` form.
    static func parseAlarmTime(_ text: String) -> Date? {
        let regex = try! NSRegularExpression(pattern: "^(\\d{1,2}):(\\d{2})$")
        let string = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: string.length)) else {
            return NativeTool.parseDate(text)
        }
        let calendar = Calendar.current
        var components = calendar.dateComponents([.year, .month, .day], from: Date())
        components.hour = (string.substring(with: match.range(at: 1)) as NSString).integerValue
        components.minute = (string.substring(with: match.range(at: 2)) as NSString).integerValue
        components.second = 0
        guard let date = calendar.date(from: components) else { return nil }
        return date > Date() ? date : calendar.date(byAdding: .day, value: 1, to: date)
    }

    #if canImport(AlarmKit) && !targetEnvironment(macCatalyst)

    // MARK: - Authorization

    /// Serializes authorization requests so two commands can't race the system dialog.
    private static let authQueue = DispatchQueue(label: "com.usesenko.alarm.auth")

    /// Prints the `authorization_denied` envelope and returns false unless AlarmKit access is granted.
    private static func ensureAuthorization(_ call: NativeToolCall, _ action: String) -> Bool {
        var authorized = false
        var authError: Error?
        authQueue.sync {
            let done = DispatchSemaphore(value: 0)
            AlarmOffloadBridge.requestAuthorization { granted, error in
                authorized = granted
                authError = error
                done.signal()
            }
            _ = done.wait(timeout: .now() + 30)
        }
        guard !authorized else { return true }
        let hint = "To grant access, open Settings > Privacy & Security > Alarms and enable Senko."
        let message = authError.map { "AlarmKit authorization failed: \($0.localizedDescription). \(hint)" }
            ?? "AlarmKit authorization denied. \(hint)"
        call.fail(action, .authorizationDenied, message)
        return false
    }

    // MARK: - Commands

    private static func set(_ call: NativeToolCall) -> Int32 {
        guard let timeText = call.value("--time") else {
            _ = call.help(help)
            return call.usage("set", "Required: --time <HH:MM|ISO>")
        }
        guard let fireDate = parseAlarmTime(timeText) else {
            _ = call.help(help)
            return call.usage("set", "Invalid time format. Use HH:MM or ISO 8601.")
        }
        guard ensureAuthorization(call, "set") else { return NativeTool.Exit.authDenied }

        let label = call.value("--label") ?? "Alarm"
        let repeatMode = call.value("--repeat") ?? "none"
        var result: AlarmBridgeCreation?
        var failure: Error?
        let done = DispatchSemaphore(value: 0)
        AlarmOffloadBridge.scheduleAlarm(withId: UUID().uuidString, fireDate: fireDate, label: label,
                                         repeatMode: repeatMode) { data, error in
            result = data
            failure = error
            done.signal()
        }
        _ = done.wait(timeout: .now() + 15)

        guard failure == nil, let result else {
            let message = failure.map { "Failed to schedule alarm: \($0.localizedDescription)" }
                ?? "Failed to schedule alarm (timeout)."
            return call.fail("set", .internalError, message)
        }
        var data = result.object
        data["time"] = NativeTool.format(fireDate)
        data["view_url"] = viewURL
        data["hint"] = "Alarm is now visible on the Senko home screen. Open senko://views/alarm to manage alarms."
        return call.ok("set", data)
    }

    private static func timer(_ call: NativeToolCall) -> Int32 {
        guard let durationText = call.value("--duration") else {
            _ = call.help(help)
            return call.usage("timer", "Required: --duration <seconds|5m|1h>")
        }
        let duration = parseDuration(durationText)
        guard duration > 0 else {
            _ = call.help(help)
            return call.usage("timer", "Invalid duration. Use seconds or shorthand (5m, 1h).")
        }
        guard ensureAuthorization(call, "timer") else { return NativeTool.Exit.authDenied }

        let label = call.value("--label") ?? "Timer"
        var result: AlarmBridgeCreation?
        var failure: Error?
        let done = DispatchSemaphore(value: 0)
        AlarmOffloadBridge.scheduleTimer(withId: UUID().uuidString, duration: duration, label: label) { data, error in
            result = data
            failure = error
            done.signal()
        }
        _ = done.wait(timeout: .now() + 15)

        guard failure == nil, let result else {
            let message = failure.map { "Failed to schedule timer: \($0.localizedDescription)" }
                ?? "Failed to schedule timer (timeout)."
            return call.fail("timer", .internalError, message)
        }
        var data = result.object
        data["fires_at"] = NativeTool.format(Date(timeIntervalSinceNow: duration))
        data["view_url"] = viewURL
        data["hint"] = "Timer is now visible on the Senko home screen. Open senko://views/alarm to manage alarms."
        return call.ok("timer", data)
    }

    private static func list(_ call: NativeToolCall) -> Int32 {
        guard ensureAuthorization(call, "list") else { return NativeTool.Exit.authDenied }

        var alarms: [AlarmBridgeEntry]?
        var failure: Error?
        let done = DispatchSemaphore(value: 0)
        AlarmOffloadBridge.listAlarms { list, error in
            alarms = list
            failure = error
            done.signal()
        }
        _ = done.wait(timeout: .now() + 15)

        if let failure {
            return call.fail("list", .internalError, "Failed to list alarms: \(failure.localizedDescription)")
        }
        let items = alarms ?? []
        return call.ok("list", [
            "alarms": items.map(\.object),
            "count": items.count,
            "backend": "alarmkit",
            "view_url": viewURL,
        ])
    }

    private static func cancel(_ call: NativeToolCall) -> Int32 {
        let cancelAll = call.has("--all")
        let id = call.value("--id")
        guard cancelAll || id != nil else {
            _ = call.help(help)
            return call.usage("cancel", "Required: --id <identifier> or --all")
        }
        guard ensureAuthorization(call, "cancel") else { return NativeTool.Exit.authDenied }

        let done = DispatchSemaphore(value: 0)
        var failure: Error?
        guard let id, !cancelAll else {
            var count = 0
            AlarmOffloadBridge.cancelAllAlarms { cancelled, error in
                count = cancelled
                failure = error
                done.signal()
            }
            _ = done.wait(timeout: .now() + 15)
            if let failure {
                return call.fail("cancel", .internalError, "Failed to cancel alarms: \(failure.localizedDescription)")
            }
            return call.ok("cancel", ["cancelled_all": true, "cancelled_count": count, "backend": "alarmkit"])
        }

        var success = false
        AlarmOffloadBridge.cancelAlarm(withId: id) { ok, error in
            success = ok
            failure = error
            done.signal()
        }
        _ = done.wait(timeout: .now() + 15)
        guard failure == nil, success else {
            let message = failure.map { "Failed to cancel alarm: \($0.localizedDescription)" }
                ?? "Failed to cancel alarm: invalid ID or not found."
            return call.fail("cancel", .internalError, message)
        }
        return call.ok("cancel", ["cancelled_id": id, "backend": "alarmkit"])
    }

    #endif
}
