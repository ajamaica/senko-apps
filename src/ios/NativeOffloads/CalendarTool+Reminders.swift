import CoreLocation
import EventKit

/// Reminder subcommands, reached as `apple-calendar reminders|remind|update-reminder|…`
/// and as `apple-reminders list|create|update|…`. Both report `tool: "apple-calendar"`.
extension CalendarTool {

    static func reminders(_ call: NativeToolCall) -> Int32 {
        if let error = requestAccess(to: .reminder) { return denied(call, "reminders", error) }
        let limit = call.value("--limit").map(integer) ?? defaultLimit
        let calendars: [EKCalendar]? = call.value("--list").map { name in
            store.calendars(for: .reminder).filter { $0.title.localizedCaseInsensitiveContains(name) }
        }
        let predicate = if call.has("--completed") {
            store.predicateForCompletedReminders(withCompletionDateStarting: nil, ending: nil, calendars: calendars)
        } else if call.has("--incomplete") {
            store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: calendars)
        } else {
            store.predicateForReminders(in: calendars)
        }
        let reminders = fetchReminders(predicate) ?? []

        let wantBlock = call.has("--block")
        var items: [[String: Any]] = []
        // --block only: also flags due dates without a time of day.
        var blockItems: [[String: Any]] = []
        for reminder in reminders.prefix(max(limit, 0)) {
            var d: [String: Any] = [
                "id": reminder.calendarItemIdentifier,
                "title": reminder.title ?? "",
                "completed": reminder.isCompleted,
                "list": reminder.calendar?.title ?? "",
                "priority": reminder.priority,
                "notes": reminder.notes ?? NSNull(),
            ]
            if let components = reminder.dueDateComponents {
                d["due"] = Calendar.current.date(from: components).map(NativeTool.format) ?? NSNull()
            }
            // Present only for geofenced / repeating reminders, like events report their rule.
            if let location = locationDict(reminder) { d["location"] = location }
            if reminder.hasRecurrenceRules, let rule = reminder.recurrenceRules?.first { d["recurrence"] = recurrenceDict(rule) }
            items.append(d)
            if wantBlock {
                if let components = reminder.dueDateComponents, components.hour == nil { d["due_date_only"] = true }
                blockItems.append(d)
            }
        }

        var data: [String: Any] = ["reminders": items, "count": items.count]
        if reminders.count > limit {
            data["_warning"] = truncationWarning(limit: limit, total: reminders.count)
            data["total_available"] = reminders.count
        }
        if wantBlock {
            // A single matched list names the card; otherwise the bridge uses the items' common list, if any.
            let blockList = calendars?.count == 1 ? calendars?.first?.title : nil
            data["checklist_block"] = CalendarBlockBridge.checklistBlock(forReminders: blockItems.map { $0 as NSDictionary }, list: blockList)
        }
        return call.ok("reminders", data)
    }

    static func remind(_ call: NativeToolCall) -> Int32 {
        if let error = requestAccess(to: .reminder) { return denied(call, "remind", error) }
        guard let title = call.value("--title") else {
            _ = call.help(help)
            return call.usage("remind", "Required: --title")
        }

        let reminder = EKReminder(eventStore: store)
        reminder.title = title
        var dueDate: Date?
        if let text = call.value("--due"), let due = NativeTool.parseDate(text) {
            dueDate = due
            reminder.dueDateComponents = dueComponents(due)
        }

        // Same recurrence flags as `create`, anchored on the due date: a repeating
        // reminder needs one to repeat from. Checked before saving so a bad rule fails
        // the command instead of creating a one-off reminder.
        let rule: EKRecurrenceRule?
        do {
            rule = try recurrenceRule(call, anchor: dueDate)
        } catch {
            return call.usage("remind", error.message)
        }
        if rule != nil, dueDate == nil {
            return call.usage("remind", "--recur requires --due: a repeating reminder needs a due date to repeat from.")
        }
        if let rule { reminder.recurrenceRules = [rule] }

        if let notes = call.value("--notes") { reminder.notes = notes }
        if let priority = call.value("--priority") { reminder.priority = integer(priority) }

        // EventKit has no public API for subtasks (through iOS 26.5), and the private
        // setters aren't App Store safe, so refuse before creating an orphan reminder.
        if call.value("--parent-id") != nil {
            return call.fail("remind", .notAvailable,
                             "Reminder subtasks are not supported: iOS (through 26.5) provides no public EventKit API to set a parent/child relationship, so --parent-id cannot be honored. Create the reminder without --parent-id, or nest it manually in the Reminders app.",
                             exit: NativeTool.Exit.notAvailable)
        }

        if let name = call.value("--list"), let list = calendar(named: name, for: .reminder) { reminder.calendar = list }
        if reminder.calendar == nil { reminder.calendar = store.defaultCalendarForNewReminders() }

        // Before saving, so a denial or a bad coordinate leaves nothing half-configured.
        if let failed = applyLocationAlarm(call, to: reminder, action: "remind") { return failed }

        if NativeTool.isCancelled { return 130 }
        do {
            try store.save(reminder, commit: true)
        } catch {
            return call.fail("remind", .internalError, error.localizedDescription)
        }

        var data: [String: Any] = [
            "id": reminder.calendarItemIdentifier,
            "title": title,
            "list": reminder.calendar?.title ?? "",
        ]
        if let location = locationDict(reminder) { data["location"] = location }
        if reminder.hasRecurrenceRules, let rule = reminder.recurrenceRules?.first { data["recurrence"] = recurrenceDict(rule) }
        return call.ok("remind", data)
    }

    static func updateReminder(_ call: NativeToolCall) -> Int32 {
        if let error = requestAccess(to: .reminder) { return denied(call, "update", error) }
        guard let id = call.value("--id") else { return call.usage("update", "Required: --id <reminder_id>") }
        guard let reminder = fetchReminder(id) else {
            return call.fail("update", .noData, "Reminder not found with id '\(id)'")
        }

        if let title = call.value("--title") { reminder.title = title }
        if let text = call.value("--due"), let due = NativeTool.parseDate(text) { reminder.dueDateComponents = dueComponents(due) }
        if let notes = call.value("--notes") { reminder.notes = notes }
        if let priority = call.value("--priority") { reminder.priority = integer(priority) }
        if let name = call.value("--list"), let list = calendar(named: name, for: .reminder) { reminder.calendar = list }

        // The rule is anchored on the effective due date: the new --due, else the stored one.
        let effectiveDue = reminder.dueDateComponents.flatMap { Calendar.current.date(from: $0) }
        let rule: EKRecurrenceRule?
        do {
            rule = try recurrenceRule(call, anchor: effectiveDue)
        } catch {
            return call.usage("update", error.message)
        }
        if rule != nil, effectiveDue == nil {
            return call.usage("update", "--recur requires the reminder to have a due date: pass --due, or set one first.")
        }
        if call.has("--clear-recur") { reminder.recurrenceRules = nil }
        if let rule { reminder.recurrenceRules = [rule] }

        if call.has("--clear-location") { removeLocationAlarms(reminder) }
        if let failed = applyLocationAlarm(call, to: reminder, action: "update") { return failed }

        if NativeTool.isCancelled { return 130 }
        do {
            try store.save(reminder, commit: true)
        } catch {
            return call.fail("update", .internalError, error.localizedDescription)
        }

        var data: [String: Any] = [
            "id": reminder.calendarItemIdentifier,
            "title": reminder.title ?? "",
            "completed": reminder.isCompleted,
            "list": reminder.calendar?.title ?? "",
            "priority": reminder.priority,
            "notes": reminder.notes ?? NSNull(),
        ]
        if let components = reminder.dueDateComponents {
            data["due"] = Calendar.current.date(from: components).map(NativeTool.format) ?? NSNull()
        }
        if let location = locationDict(reminder) { data["location"] = location }
        if reminder.hasRecurrenceRules, let rule = reminder.recurrenceRules?.first { data["recurrence"] = recurrenceDict(rule) }
        return call.ok("update", data)
    }

    static func completeReminder(_ call: NativeToolCall) -> Int32 {
        if let error = requestAccess(to: .reminder) { return denied(call, "complete", error) }
        guard let id = call.value("--id") else { return call.usage("complete", "Required: --id <reminder_id>") }
        let undo = call.has("--undo")
        guard let reminder = fetchReminder(id) else {
            return call.fail("complete", .noData, "Reminder not found with id '\(id)'")
        }
        reminder.isCompleted = !undo

        if NativeTool.isCancelled { return 130 }
        do {
            try store.save(reminder, commit: true)
        } catch {
            return call.fail("complete", .internalError, error.localizedDescription)
        }
        return call.ok("complete", [
            "id": reminder.calendarItemIdentifier,
            "title": reminder.title ?? "",
            "completed": reminder.isCompleted,
            "list": reminder.calendar?.title ?? "",
        ])
    }

    static func deleteReminder(_ call: NativeToolCall) -> Int32 {
        if let error = requestAccess(to: .reminder) { return denied(call, "delete", error) }
        guard let id = call.value("--id") else { return call.usage("delete", "Required: --id <reminder_id>") }
        guard let reminder = fetchReminder(id) else {
            return call.fail("delete", .noData, "Reminder not found with id '\(id)'")
        }
        let title = reminder.title ?? ""
        let list = reminder.calendar?.title ?? ""

        if NativeTool.isCancelled { return 130 }
        do {
            try store.remove(reminder, commit: true)
        } catch {
            return call.fail("delete", .internalError, error.localizedDescription)
        }
        return call.ok("delete", ["id": id, "title": title, "list": list, "deleted": true])
    }

    // MARK: - Helpers

    private static func dueComponents(_ due: Date) -> DateComponents {
        Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: due)
    }

    private static func fetchReminder(_ id: String) -> EKReminder? {
        fetchReminders(store.predicateForReminders(in: nil))?.first { $0.calendarItemIdentifier == id }
    }

    // MARK: - Location alarms

    // `--lat/--lng/--location-name/--radius/--proximity` attach a geofence alarm
    // (EKStructuredLocation + proximity), as the Reminders app does for
    // "remind me when I arrive/leave".

    /// The reminder's geofence alarm, if any, as reported by list/create/update.
    private static func locationDict(_ reminder: EKReminder) -> [String: Any]? {
        for alarm in reminder.alarms ?? [] {
            guard let location = alarm.structuredLocation, alarm.proximity != .none else { continue }
            var d: [String: Any] = ["name": location.title ?? ""]
            if let geo = location.geoLocation {
                d["latitude"] = geo.coordinate.latitude
                d["longitude"] = geo.coordinate.longitude
            }
            d["radius_m"] = location.radius
            d["proximity"] = alarm.proximity == .leave ? "leave" : "enter"
            return d
        }
        return nil
    }

    private static func removeLocationAlarms(_ reminder: EKReminder) {
        for alarm in reminder.alarms ?? [] where alarm.structuredLocation != nil && alarm.proximity != .none {
            reminder.removeAlarm(alarm)
        }
    }

    /// A number with nothing after it. `doubleValue` would read garbage as 0, a valid coordinate.
    private static func strictDouble(_ text: String) -> Double? {
        let scanner = Scanner(string: text)
        guard let value = scanner.scanDouble(), scanner.isAtEnd else { return nil }
        return value
    }

    /// Adds or replaces the geofence alarm from the location flags. Nil when there
    /// are none or it was attached; otherwise prints the error and returns its exit code.
    private static func applyLocationAlarm(_ call: NativeToolCall, to reminder: EKReminder, action: String) -> Int32? {
        let latText = call.value("--lat")
        let lngText = call.value("--lng")
        let name = call.value("--location-name")
        let radiusText = call.value("--radius")
        let proximityText = call.value("--proximity")
        if latText == nil, lngText == nil, name == nil, radiusText == nil, proximityText == nil { return nil }

        guard let latText, let lngText else {
            return call.usage(action, "Location reminders need both --lat and --lng (WGS-84 decimal degrees). Optional: --location-name <text>, --radius <meters>, --proximity enter|leave.")
        }
        guard let lat = strictDouble(latText), !(lat < -90 || lat > 90),
              let lng = strictDouble(lngText), !(lng < -180 || lng > 180) else {
            return call.usage(action, "Invalid coordinates: --lat '\(latText)' --lng '\(lngText)'. Expect WGS-84 decimal degrees, lat in [-90,90], lng in [-180,180].")
        }
        var radius = 0.0  // 0 = the system's default geofence radius
        if let radiusText {
            guard let value = strictDouble(radiusText), !(value < 0) else {
                return call.usage(action, "Invalid --radius '\(radiusText)'. Expect a non-negative number of meters.")
            }
            radius = value
        }
        var proximity = EKAlarmProximity.enter
        if let proximityText {
            func matches(_ word: String) -> Bool { proximityText.caseInsensitiveCompare(word) == .orderedSame }
            if matches("enter") || matches("arrive") {
                proximity = .enter
            } else if matches("leave") || matches("exit") {
                proximity = .leave
            } else {
                return call.usage(action, "Invalid --proximity '\(proximityText)'. Use 'enter' (arrive) or 'leave'.")
            }
        }

        guard locationAuthorized() else {
            return denied(call, action, "Location access is required for location-based reminders. To grant access, open Settings > Privacy & Security > Location Services and enable Senko. Time-based reminders (--due) work without location access.")
        }

        // Replace, so repeated updates don't stack geofences. Time alarms stay.
        removeLocationAlarms(reminder)
        let location = EKStructuredLocation(title: name.flatMap { $0.isEmpty ? nil : $0 } ?? String(format: "%.4f,%.4f", lat, lng))
        location.geoLocation = CLLocation(latitude: lat, longitude: lng)
        location.radius = radius
        let alarm = EKAlarm()
        alarm.structuredLocation = location
        alarm.proximity = proximity
        reminder.addAlarm(alarm)
        return nil
    }

    /// Whether geofence alarms can work: asks for When In Use access the first time.
    /// The system monitors the geofence once the reminder is saved; this gate makes a
    /// denial an actionable error instead of an alarm that never fires.
    private static func locationAuthorized() -> Bool {
        // CLLocationManager wants a run-loop thread; main matches apple-location.
        nonisolated(unsafe) let manager = DispatchQueue.main.sync { CLLocationManager() }
        var status = manager.authorizationStatus
        if status == .notDetermined {
            let observer = LocationAuthorizationObserver()
            DispatchQueue.main.async {
                manager.delegate = observer  // reports the current status right away
                manager.requestWhenInUseAuthorization()
            }
            // First signal is the initial status; the second is the user's answer.
            _ = observer.semaphore.wait(timeout: .now() + 5)
            _ = observer.semaphore.wait(timeout: .now() + 60)
            status = manager.authorizationStatus
            withExtendedLifetime(observer) {}
        }
        return status == .authorizedWhenInUse || status == .authorizedAlways
    }
}

/// Signals on every authorization change so `locationAuthorized` can wait for the answer.
private final class LocationAuthorizationObserver: NSObject, CLLocationManagerDelegate, @unchecked Sendable {
    let semaphore = DispatchSemaphore(value: 0)

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        semaphore.signal()
    }
}
