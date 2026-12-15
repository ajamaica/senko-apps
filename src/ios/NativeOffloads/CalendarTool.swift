import EventKit
import UIKit

/// `apple-calendar`: query and manage calendar events and reminders. The
/// reminder subcommands live in CalendarTool+Reminders.swift and are shared
/// with `apple-reminders`.
enum CalendarTool {
    static let name = "apple-calendar"

    static let help = """
        apple-calendar - Query and manage iOS calendar events and reminders

        USAGE:
          apple-calendar <command> [options]

        COMMANDS:
          list              List calendar events
          reminders         List reminders
          freebusy          Show free/busy time slots
          calendars         List all calendars
          create            Create a new event
          update            Update an existing event
          delete            Delete an event
          remind            Create a new reminder
          update-reminder   Update an existing reminder
          complete-reminder Complete or uncomplete a reminder
          delete-reminder   Delete a reminder

        OPTIONS FOR EVERY COMMAND:
          --help, -h           Print this help and exit with status 0; runs nothing else
          --compact            Print the JSON on one line, not indented with sorted keys
          -q, --quiet          Print only "data" ({} if none); on failure only "error"

        DATE OPTIONS:
          --start <datetime>   Start time (ISO 8601 or relative: -7d, -2h)
          --end <datetime>     End time
          --days <N>           Last N days
          --today              Equivalent to --days 1
          --limit <N>          Maximum number of results

        LIST OPTIONS:
          --calendar <name>    Filter by calendar name
          --block              list: add agenda_block (a ```agenda card); reminders: add
                               checklist_block (a ```checklist card). Paste it verbatim.

        CREATE OPTIONS:
          --title <title>      Event title (required)
          --start <datetime>   Start time (required)
          --end <datetime>     End time (required)
          --calendar <name>    Calendar to add to
          --location <loc>     Event location
          --notes <text>       Event notes
          --alarm <minutes>    Alarm minutes before event
          --all-day            All-day event; --start/--end are the first and last day
          --dry-run            Validate exactly like create, resolve the calendar, save nothing
          --block              With --dry-run: add agenda_block, a draft card the user can add
          --recur <freq>       Repeat: daily, weekly, monthly, or yearly.
                               Omit for a one-off event (default).
          --recur-interval <N> Repeat every N periods (default 1; 2 = every other week)
          --recur-days <days>  Weekdays for weekly/monthly/yearly rules, comma-separated
                               (e.g. fri or mon,wed,fri). Defaults to the --start weekday.
                               Not valid with --recur daily.
          --recur-until <date> Repeat until this date (ISO 8601). Omit both this and
                               --recur-count to repeat forever.
          --recur-count <N>    Stop after N occurrences. Mutually exclusive with
                               --recur-until.

        REMIND OPTIONS:
          --title <title>      Reminder title (required)
          --due <datetime>     Due date
          --list <name>        Reminder list name
          --priority <0-9>     Priority level
          --notes <text>       Reminder notes
          --lat <deg>          Geofence latitude (WGS-84). Requires --lng.
          --lng <deg>          Geofence longitude (WGS-84). Requires --lat.
          --location-name <t>  Label shown for the place (default: "lat,lng")
          --radius <meters>    Geofence radius (omit to use the system default)
          --proximity <p>      enter (default) = alert on arrival; leave = on departure
          --recur <freq>       Repeat: daily, weekly, monthly, yearly (requires --due).
                               Same --recur-interval / --recur-days / --recur-until /
                               --recur-count flags as CREATE.

        UPDATE OPTIONS:
          --id <event_id>      Event ID (required, from list output)
          --title <title>      New title
          --start <datetime>   New start time
          --end <datetime>     New end time
          --calendar <name>    Move to a different calendar
          --location <loc>     New location
          --notes <text>       New notes
          --alarm <minutes>    New alarm (replaces existing)
          --occurrence-date <datetime>  For recurring events: the start of the specific
                               occurrence to edit (from list 'occurrence_date'). Without it,
                               the series master is edited. Falls back to --start if omitted.
          --span <this|future|all>  Scope of change for recurring events (default: this).
                               this = only this occurrence; future/all = this and later.

        DELETE OPTIONS:
          --id <event_id>      Event ID (required, from list output)
          --occurrence-date <datetime>  For recurring events: the start of the specific
                               occurrence to delete (from list 'occurrence_date').
          --span <this|future|all>  Scope of deletion for recurring events (default: this).

        UPDATE-REMINDER OPTIONS:
          --id <reminder_id>   Reminder ID (required)
          --title <title>      New title
          --due <datetime>     New due date
          --list <name>        Move to a different list
          --priority <0-9>     New priority
          --notes <text>       New notes
          --lat/--lng/--location-name/--radius/--proximity
                               Add or replace the geofence (same as REMIND)
          --recur/--recur-*    Add or replace the repeat rule (same as REMIND)
          --clear-recur        Make the reminder non-repeating
          --clear-location     Remove an existing geofence alarm

        COMPLETE-REMINDER OPTIONS:
          --id <reminder_id>   Reminder ID (required)
          --undo               Mark as incomplete instead

        DELETE-REMINDER OPTIONS:
          --id <reminder_id>   Reminder ID (required)

        EXAMPLES:
          apple-calendar list --today
          apple-calendar list --days 7 --compact -q
          apple-calendar freebusy --start 2026-02-24T09:00 --end 2026-02-24T18:00
          apple-calendar create --title "Meeting" --start 2026-02-25T14:00 --end 2026-02-25T15:00
          # Every Friday at 23:00, forever — one native recurring event, not many copies:
          apple-calendar create --title "Book train ticket home" \\
              --start 2026-02-27T23:00 --end 2026-02-27T23:15 --recur weekly --recur-days fri
          # Every other Monday and Wednesday, 10 times:
          apple-calendar create --title "Standup" --start 2026-03-02T09:30 --end 2026-03-02T09:45 \\
              --recur weekly --recur-interval 2 --recur-days mon,wed --recur-count 10
          apple-calendar remind --title "Buy groceries" --due 2026-02-25T18:00
          # Alert on arrival at a place (geofence, no due date needed):
          apple-calendar remind --title "Pick up parcel" --location-name "Shenzhen North" \\
              --lat 22.6099 --lng 114.0289 --radius 200 --proximity enter
          apple-calendar calendars

        """

    static let defaultLimit = 100

    /// One store for the app, as Apple recommends; EKEventStore is thread-safe.
    nonisolated(unsafe) static let store = EKEventStore()
    /// Serializes permission requests so concurrent commands don't stack dialogs.
    private static let authQueue = DispatchQueue(label: "com.usesenko.calendar.auth")

    struct InvalidArgument: Error {
        let message: String
        init(_ message: String) { self.message = message }
    }

    static func run(_ call: NativeToolCall) -> Int32 {
        if call.wantsHelp { return call.help(help) }
        if let refused = call.refuseInBackgroundCheck() { return refused }
        guard let subcommand = call.subcommand else {
            _ = call.help(help)
            return call.usage("unknown", "No command specified. Use --help for usage.")
        }
        switch subcommand {
        case "list": return list(call)
        case "reminders": return reminders(call)
        case "freebusy": return freeBusy(call)
        case "calendars": return calendars(call)
        case "create": return create(call)
        case "update": return update(call)
        case "delete": return delete(call)
        case "remind": return remind(call)
        case "update-reminder": return updateReminder(call)
        case "complete-reminder": return completeReminder(call)
        case "delete-reminder": return deleteReminder(call)
        default:
            _ = call.help(help)
            return call.usage(subcommand, "Unknown command '\(subcommand)'. Valid commands: list, reminders, freebusy, calendars, create, update, delete, remind, update-reminder, complete-reminder, delete-reminder. Use --help for details.")
        }
    }

    // MARK: - Authorization

    /// Requests full access to events or reminders, waiting up to 30 s on the
    /// guest thread. Nil when granted, otherwise the error message.
    static func requestAccess(to entity: EKEntityType) -> String? {
        let answer = Slot<(granted: Bool, error: Error?)>()
        let done = DispatchSemaphore(value: 0)
        authQueue.sync {
            let completion: EKEventStoreRequestAccessCompletionHandler = { granted, error in
                answer.value = (granted, error)
                done.signal()
            }
            if entity == .event {
                store.requestFullAccessToEvents(completion: completion)
            } else {
                store.requestFullAccessToReminders(completion: completion)
            }
        }
        guard NativeTool.wait(done, seconds: 30) else { return "Authorization interrupted or timed out" }
        let result = answer.value
        if result?.granted == true { return nil }
        let (noun, pane) = entity == .event ? ("Calendar", "Calendars") : ("Reminders", "Reminders")
        let reason = result?.error?.localizedDescription ?? "\(noun) access not granted"
        return "\(reason). To grant access, open Settings > Privacy & Security > \(pane) and enable Senko."
    }

    static func denied(_ call: NativeToolCall, _ action: String, _ message: String) -> Int32 {
        call.fail(action, .authorizationDenied, message, exit: NativeTool.Exit.authDenied)
    }

    // MARK: - Helpers

    /// `-[NSString integerValue]`: leading integer, 0 for garbage.
    static func integer(_ text: String) -> Int { (text as NSString).integerValue }

    /// The first calendar of `type` whose title contains `name`, case-insensitively.
    static func calendar(named name: String, for type: EKEntityType) -> EKCalendar? {
        store.calendars(for: type).first { $0.title.localizedCaseInsensitiveContains(name) }
    }

    /// Reminders matching `predicate`, waiting up to 10 s (nil on timeout or cancel).
    static func fetchReminders(_ predicate: NSPredicate) -> [EKReminder]? {
        let fetched = Slot<[EKReminder]>()
        let done = DispatchSemaphore(value: 0)
        store.fetchReminders(matching: predicate) { reminders in
            fetched.value = reminders
            done.signal()
        }
        _ = NativeTool.wait(done, seconds: 10)
        return fetched.value
    }

    private static func sortedEvents(from start: Date, to end: Date) -> [EKEvent] {
        store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
            .sorted { $0.compareStartDate(with: $1) == .orderedAscending }
    }

    /// `--today`, `--days N`, or `--start`/`--end` (default: the last 24 hours).
    /// A nil bound means the given value didn't parse.
    private static func dateRange(_ call: NativeToolCall) -> (start: Date?, end: Date?) {
        let calendar = Calendar.current
        if call.has("--today") {
            let start = calendar.startOfDay(for: Date())
            return (start, calendar.date(byAdding: .day, value: 1, to: start))
        }
        if let daysText = call.value("--days") {
            var days = integer(daysText)
            if days <= 0 { days = 7 }
            return (calendar.startOfDay(for: Date(timeIntervalSinceNow: -Double(days) * 86_400)), Date())
        }
        let start: Date? = if let text = call.value("--start") { NativeTool.parseDate(text) } else { Date(timeIntervalSinceNow: -86_400) }
        let end: Date? = if let text = call.value("--end") { NativeTool.parseDate(text) } else { Date() }
        return (start, end)
    }

    private static let invalidRange = "Invalid or missing date range. Check --start/--end format (ISO 8601 or relative like -7d)."

    static func truncationWarning(limit: Int, total: Int) -> String {
        "Results truncated by --limit. Returned \(limit) of \(total) total records. Use a larger --limit to retrieve more data."
    }

    // MARK: - Events

    static func eventDict(_ event: EKEvent) -> [String: Any] {
        var d: [String: Any] = [
            "id": event.eventIdentifier ?? "",
            "title": event.title ?? "",
            // `id` is shared by every occurrence of a recurring event; `occurrence_date`
            // (this instance's start) is what lets update/delete target one occurrence.
            "is_recurring": event.hasRecurrenceRules,
            "occurrence_date": event.startDate.map(NativeTool.format) ?? NSNull(),
            "start": event.startDate.map(NativeTool.format) ?? NSNull(),
            "end": event.endDate.map(NativeTool.format) ?? NSNull(),
            "location": event.location ?? NSNull(),
            "calendar": event.calendar?.title ?? "",
            "is_all_day": event.isAllDay,
            "notes": event.notes ?? NSNull(),
            "url": event.url?.absoluteString ?? NSNull(),
        ]
        if event.hasRecurrenceRules, let rule = event.recurrenceRules?.first {
            d["recurrence"] = recurrenceDict(rule)
        }
        if event.hasAlarms, let alarms = event.alarms, !alarms.isEmpty {
            d["alarms"] = alarms.map { ["minutes_before": -$0.relativeOffset / 60.0] }
        }
        if let attendees = event.attendees, !attendees.isEmpty {
            d["attendees"] = attendees.map { participant -> [String: Any] in
                let status = switch participant.participantStatus {
                case .accepted: "accepted"
                case .declined: "declined"
                case .tentative: "tentative"
                default: "pending"
                }
                return ["name": participant.name ?? "", "status": status]
            }
        }
        return d
    }

    /// `eventDict` plus the calendar color the agenda block draws; only for --block,
    /// so plain `list` output is unchanged.
    private static func eventBlockDict(_ event: EKEvent) -> [String: Any] {
        var d = eventDict(event)
        d["calendar_color"] = CalendarBlockBridge.hexColor(event.calendar?.cgColor) ?? NSNull()
        return d
    }

    private static func list(_ call: NativeToolCall) -> Int32 {
        if let error = requestAccess(to: .event) { return denied(call, "list", error) }
        let range = dateRange(call)
        guard var start = range.start, var end = range.end else { return call.usage("list", invalidRange) }
        // EventKit raises if start > end.
        if start > end { swap(&start, &end) }
        // Negative counts as 0, as `reminders` treats it.
        let limit = max(call.value("--limit").map(integer) ?? defaultLimit, 0)

        var predicate: NSPredicate?
        var exception: NSString?
        let built = SenkoCatchObjCException({
            predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        }, &exception)
        guard built, let predicate else {
            // The catcher reports "<name>: <reason>"; the message carries only the reason.
            let text = (exception as String?) ?? ""
            let reason = text.range(of: ": ").map { String(text[$0.upperBound...]) } ?? text
            return call.usage("list", "Failed to create event predicate: \(reason)")
        }
        var events = store.events(matching: predicate).sorted { $0.compareStartDate(with: $1) == .orderedAscending }
        if let filter = call.value("--calendar") {
            events = events.filter { $0.calendar?.title.localizedCaseInsensitiveContains(filter) ?? false }
        }
        let total = events.count
        if total > limit { events = Array(events[..<limit]) }

        let wantBlock = call.has("--block")
        let dicts = events.map { wantBlock ? eventBlockDict($0) : eventDict($0) }
        var data: [String: Any] = [
            "events": dicts,
            "range": ["start": NativeTool.format(start), "end": NativeTool.format(end)],
            "count": dicts.count,
        ]
        if total > limit {
            data["_warning"] = truncationWarning(limit: limit, total: total)
            data["total_available"] = total
        }
        if wantBlock {
            data["agenda_block"] = CalendarBlockBridge.agendaBlock(forEvents: dicts.map { $0 as NSDictionary }, draft: false)
        }
        return call.ok("list", data)
    }

    private static func freeBusy(_ call: NativeToolCall) -> Int32 {
        if let error = requestAccess(to: .event) { return denied(call, "freebusy", error) }
        let range = dateRange(call)
        guard var start = range.start, var end = range.end else { return call.usage("freebusy", invalidRange) }
        // EventKit raises if start > end; swap like `list`.
        if start > end { swap(&start, &end) }

        let busy: [[String: String]] = sortedEvents(from: start, to: end).filter { !$0.isAllDay }.map {
            ["start": $0.startDate.map(NativeTool.format) ?? "",
             "end": $0.endDate.map(NativeTool.format) ?? "",
             "title": $0.title ?? ""]
        }
        // Free slots are the gaps between busy blocks, read back from their formatted times.
        var free: [[String: String]] = []
        var cursor = start
        for slot in busy {
            if let busyStart = NativeTool.parseDate(slot["start"]), cursor < busyStart {
                free.append(["start": NativeTool.format(cursor), "end": slot["start"] ?? ""])
            }
            if let busyEnd = NativeTool.parseDate(slot["end"]), busyEnd > cursor { cursor = busyEnd }
        }
        if cursor < end { free.append(["start": NativeTool.format(cursor), "end": NativeTool.format(end)]) }
        return call.ok("freebusy", ["busy": busy, "free": free])
    }

    private static func calendars(_ call: NativeToolCall) -> Int32 {
        if let error = requestAccess(to: .event) { return denied(call, "calendars", error) }
        let items = store.calendars(for: .event).map { calendar -> [String: Any] in
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            UIColor(cgColor: calendar.cgColor).getRed(&r, green: &g, blue: &b, alpha: &a)
            return [
                "id": calendar.calendarIdentifier,
                "title": calendar.title,
                "source": calendar.source?.title ?? "",
                "type": calendar.isSubscribed ? "subscription" : "local",
                "color": String(format: "#%02X%02X%02X", Int32(r * 255), Int32(g * 255), Int32(b * 255)),
                "is_default": calendar.calendarIdentifier == store.defaultCalendarForNewEvents?.calendarIdentifier,
            ]
        }
        return call.ok("calendars", ["calendars": items, "count": items.count])
    }

    // MARK: - Recurrence

    /// A --recur-days token: "mon", "monday" or the RFC 5545 code "mo" all work.
    private static func weekday(_ token: String) -> EKWeekday? {
        let t = token.trimmingCharacters(in: .whitespaces).lowercased()
        let prefixes: [(String, EKWeekday)] = [
            ("su", .sunday), ("mo", .monday), ("tu", .tuesday), ("we", .wednesday),
            ("th", .thursday), ("fr", .friday), ("sa", .saturday),
        ]
        return prefixes.first { t.hasPrefix($0.0) }?.1
    }

    /// The rule from the --recur* flags, or nil without --recur. Shared by events and
    /// reminders; `anchor` is what the rule repeats from (--start, or the due date) and
    /// may be nil. A malformed flag throws, so the command fails instead of saving
    /// something that silently doesn't repeat.
    static func recurrenceRule(_ call: NativeToolCall, anchor: Date?) throws(InvalidArgument) -> EKRecurrenceRule? {
        guard let freqText = call.value("--recur") else { return nil }
        let frequency: EKRecurrenceFrequency
        switch freqText.lowercased() {
        case "daily", "day": frequency = .daily
        case "weekly", "week": frequency = .weekly
        case "monthly", "month": frequency = .monthly
        case "yearly", "year", "annually": frequency = .yearly
        default:
            throw InvalidArgument("Invalid --recur value '\(freqText)'. Expected: daily, weekly, monthly, or yearly")
        }

        var interval = 1
        if let intervalText = call.value("--recur-interval") {
            interval = integer(intervalText)
            if interval < 1 {
                throw InvalidArgument("Invalid --recur-interval '\(intervalText)'. Must be a positive integer (1 = every occurrence)")
            }
        }

        // EventKit ignores weekdays on daily rules, so reject them there. A weekly rule
        // without days already repeats on the anchor's weekday.
        var days: [EKRecurrenceDayOfWeek]?
        if let daysText = call.value("--recur-days") {
            if frequency == .daily {
                throw InvalidArgument("--recur-days cannot be combined with --recur daily. Use --recur weekly --recur-days <days> for specific weekdays")
            }
            var parsed: [EKRecurrenceDayOfWeek] = []
            for token in daysText.components(separatedBy: ",") {
                guard let day = weekday(token) else {
                    throw InvalidArgument("Invalid --recur-days token '\(token.trimmingCharacters(in: .whitespaces))'. Expected day names like: mon, tue, wed, thu, fri, sat, sun")
                }
                parsed.append(EKRecurrenceDayOfWeek(day))
            }
            if !parsed.isEmpty { days = parsed }
        }

        let untilText = call.value("--recur-until")
        let countText = call.value("--recur-count")
        if untilText != nil, countText != nil {
            throw InvalidArgument("--recur-until and --recur-count are mutually exclusive. Pass only one")
        }
        var end: EKRecurrenceEnd?
        if let untilText {
            guard let until = NativeTool.parseDate(untilText) else {
                throw InvalidArgument("Invalid --recur-until date '\(untilText)'. Expected ISO 8601 (e.g. 2026-12-31T23:59)")
            }
            // Without an anchor (a reminder with no --due) the caller reports the missing date.
            if let anchor, until <= anchor {
                throw InvalidArgument("--recur-until must be later than the reminder's due date / the event's --start")
            }
            end = EKRecurrenceEnd(end: until)
        } else if let countText {
            let count = integer(countText)
            if count < 1 { throw InvalidArgument("Invalid --recur-count '\(countText)'. Must be a positive integer") }
            end = EKRecurrenceEnd(occurrenceCount: count)
        }

        return EKRecurrenceRule(recurrenceWith: frequency, interval: interval, daysOfTheWeek: days,
                                daysOfTheMonth: nil, monthsOfTheYear: nil, weeksOfTheYear: nil,
                                daysOfTheYear: nil, setPositions: nil, end: end)
    }

    static func recurrenceDict(_ rule: EKRecurrenceRule) -> [String: Any] {
        let frequency = switch rule.frequency {
        case .daily: "daily"
        case .weekly: "weekly"
        case .monthly: "monthly"
        case .yearly: "yearly"
        @unknown default: "unknown"
        }
        var d: [String: Any] = ["frequency": frequency, "interval": rule.interval]
        if let days = rule.daysOfTheWeek, !days.isEmpty {
            let names = ["", "sun", "mon", "tue", "wed", "thu", "fri", "sat"]
            d["days_of_week"] = days.compactMap { (1...7).contains($0.dayOfTheWeek.rawValue) ? names[$0.dayOfTheWeek.rawValue] : nil }
        }
        if let until = rule.recurrenceEnd?.endDate {
            d["until"] = NativeTool.format(until)
        } else if let count = rule.recurrenceEnd?.occurrenceCount, count > 0 {
            d["count"] = count
        } else {
            d["never_ends"] = true
        }
        return d
    }

    // MARK: - Create, update, delete

    /// Validates `create` arguments into an unsaved event. Shared by `create` and
    /// `create --dry-run`, so a draft is checked exactly like a real create.
    private static func buildEvent(_ call: NativeToolCall) throws(InvalidArgument) -> EKEvent {
        guard let title = call.value("--title"), let startText = call.value("--start"),
              let endText = call.value("--end") else { throw InvalidArgument("Required: --title, --start, --end") }
        guard var start = NativeTool.parseDate(startText), var end = NativeTool.parseDate(endText) else {
            throw InvalidArgument("Invalid date format for --start or --end")
        }
        let allDay = call.has("--all-day")
        if allDay {
            // --start/--end name the first and last day; store them as EventKit reports
            // all-day events, 00:00 of the first day to 23:59:59 of the last.
            (start, end) = CalendarBlockBridge.allDayRange(firstDay: start, lastDay: end, calendar: .current)
        }
        // Plain `create` keeps its historical leniency; all-day and drafts are strict.
        if allDay || call.has("--dry-run"), end < start { throw InvalidArgument("--end must not be before --start") }

        let rule = try recurrenceRule(call, anchor: start)

        let event = EKEvent(eventStore: store)
        event.title = title
        event.startDate = start
        event.endDate = end
        event.isAllDay = allDay
        if let rule { event.addRecurrenceRule(rule) }
        if let location = call.value("--location") { event.location = location }
        if let notes = call.value("--notes") { event.notes = notes }
        if let alarm = call.value("--alarm") {
            event.addAlarm(EKAlarm(relativeOffset: -(alarm as NSString).doubleValue * 60))
        }
        if let name = call.value("--calendar"), let calendar = calendar(named: name, for: .event) {
            event.calendar = calendar
        }
        if event.calendar == nil { event.calendar = store.defaultCalendarForNewEvents }
        return event
    }

    private static func create(_ call: NativeToolCall) -> Int32 {
        if let error = requestAccess(to: .event) { return denied(call, "create", error) }
        let event: EKEvent
        do {
            event = try buildEvent(call)
        } catch {
            _ = call.help(help)
            return call.usage("create", error.message)
        }

        // --dry-run: validated like a real create, nothing saved. With --block the output
        // carries a draft ```agenda card whose "Add to Calendar" runs the real create.
        if call.has("--dry-run") {
            // A real create would fail to save without a calendar; fail the same way.
            if event.calendar == nil { return call.fail("create", .internalError, "Failed to save event") }
            var preview: [String: Any] = [
                "dry_run": true,
                "title": event.title ?? "",
                "start": NativeTool.format(event.startDate),
                "end": NativeTool.format(event.endDate),
                "all_day": event.isAllDay,
                "calendar": event.calendar?.title ?? "",
                "is_recurring": event.hasRecurrenceRules,
            ]
            if let location = event.location, !location.isEmpty { preview["location"] = location }
            if call.has("--block") {
                // The card's Add only passes simple events; don't offer one that would drop options.
                if let omitted = CalendarBlockBridge.draftBlockOmissionReason(
                    withRecurrence: call.value("--recur") != nil,
                    alarm: call.value("--alarm") != nil,
                    notes: call.value("--notes") != nil) {
                    preview["_warning"] = omitted
                } else {
                    preview["agenda_block"] = CalendarBlockBridge.agendaBlock(forEvents: [eventBlockDict(event) as NSDictionary], draft: true)
                }
            }
            return call.ok("create", preview)
        }

        if NativeTool.isCancelled { return 130 }
        do {
            // A new series must be saved with .futureEvents: .thisEvent would keep only
            // the first occurrence and drop the rule.
            try store.save(event, span: event.hasRecurrenceRules ? .futureEvents : .thisEvent, commit: true)
        } catch {
            return call.fail("create", .internalError, error.localizedDescription)
        }

        var data: [String: Any] = [
            "id": event.eventIdentifier ?? "",
            "title": event.title ?? "",
            "start": NativeTool.format(event.startDate),
            "end": NativeTool.format(event.endDate),
            "calendar": event.calendar?.title ?? "",
            "is_recurring": event.hasRecurrenceRules,
        ]
        // Only reported for --all-day, so plain `create` output is unchanged.
        if event.isAllDay { data["all_day"] = true }
        if event.hasRecurrenceRules, let rule = event.recurrenceRules?.first { data["recurrence"] = recurrenceDict(rule) }
        return call.ok("create", data)
    }

    /// `--span future|all` → .futureEvents (EventKit has no whole-series span; future
    /// from the master covers it); anything else → .thisEvent.
    private static func span(_ call: NativeToolCall) -> EKSpan {
        guard let text = call.value("--span")?.lowercased() else { return .thisEvent }
        return text == "future" || text == "all" ? .futureEvents : .thisEvent
    }

    /// The event to operate on. `event(withIdentifier:)` always returns the series
    /// master, so with an occurrence anchor (--occurrence-date, else --start) this
    /// picks the matching occurrence nearest the anchor within ±1 day, falling back
    /// to the master.
    private static func resolveEvent(_ call: NativeToolCall, id: String) -> EKEvent? {
        guard let anchorText = call.value("--occurrence-date") ?? call.value("--start"),
              let anchor = NativeTool.parseDate(anchorText) else { return store.event(withIdentifier: id) }
        let window = store.predicateForEvents(withStart: anchor.addingTimeInterval(-86_400),
                                              end: anchor.addingTimeInterval(86_400), calendars: nil)
        var best: EKEvent?
        var bestDelta = Double.greatestFiniteMagnitude
        for event in store.events(matching: window) where event.eventIdentifier == id {
            let delta = abs(event.startDate.timeIntervalSince(anchor))
            if delta < bestDelta {
                bestDelta = delta
                best = event
            }
        }
        return best ?? store.event(withIdentifier: id)
    }

    private static func update(_ call: NativeToolCall) -> Int32 {
        if let error = requestAccess(to: .event) { return denied(call, "update", error) }
        guard let id = call.value("--id") else {
            _ = call.help(help)
            return call.usage("update", "Required: --id <event_id>")
        }
        guard let event = resolveEvent(call, id: id) else {
            return call.fail("update", .noData, "Event not found with id '\(id)'")
        }

        if let title = call.value("--title") { event.title = title }
        if let text = call.value("--start"), let date = NativeTool.parseDate(text) { event.startDate = date }
        if let text = call.value("--end"), let date = NativeTool.parseDate(text) { event.endDate = date }
        if let location = call.value("--location") { event.location = location }
        if let notes = call.value("--notes") { event.notes = notes }
        if let alarm = call.value("--alarm") {
            for existing in event.alarms ?? [] { event.removeAlarm(existing) }
            event.addAlarm(EKAlarm(relativeOffset: -(alarm as NSString).doubleValue * 60))
        }
        if let name = call.value("--calendar"), let calendar = calendar(named: name, for: .event) {
            event.calendar = calendar
        }

        if NativeTool.isCancelled { return 130 }
        do {
            try store.save(event, span: span(call), commit: true)
        } catch {
            return call.fail("update", .internalError, error.localizedDescription)
        }
        return call.ok("update", [
            "id": event.eventIdentifier ?? "",
            "title": event.title ?? "",
            "start": event.startDate.map(NativeTool.format) ?? "",
            "end": event.endDate.map(NativeTool.format) ?? "",
            "calendar": event.calendar?.title ?? "",
        ])
    }

    private static func delete(_ call: NativeToolCall) -> Int32 {
        if let error = requestAccess(to: .event) { return denied(call, "delete", error) }
        guard let id = call.value("--id") else { return call.usage("delete", "Required: --id <event_id>") }
        guard let event = resolveEvent(call, id: id) else {
            return call.fail("delete", .noData, "Event not found with id '\(id)'")
        }
        let title = event.title ?? ""
        let calendarTitle = event.calendar?.title ?? ""
        // The series master may survive a single-occurrence delete, so remember which
        // instance to check for afterwards.
        let targetStart: Date? = event.startDate

        if NativeTool.isCancelled { return 130 }
        do {
            try store.remove(event, span: span(call), commit: true)
        } catch {
            return call.fail("delete", .internalError, error.localizedDescription)
        }

        // EventKit can report success while the occurrence persists (detached instances),
        // so confirm it is gone rather than report a false `deleted: true`.
        if let targetStart {
            let window = store.predicateForEvents(withStart: targetStart.addingTimeInterval(-1),
                                                  end: targetStart.addingTimeInterval(1), calendars: nil)
            for event in store.events(matching: window)
            where event.eventIdentifier == id && abs(event.startDate.timeIntervalSince(targetStart)) < 1 {
                return call.fail("delete", .internalError,
                                 "Delete reported success but the occurrence still exists. For recurring events pass --occurrence-date and/or --span (this|future|all).")
            }
        }
        return call.ok("delete", ["id": id, "title": title, "calendar": calendarTitle, "deleted": true])
    }
}

/// Result slot written by an EventKit callback and read by the waiting guest thread.
private final class Slot<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: T?
    var value: T? {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}
