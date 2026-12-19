import Contacts
import CoreLocation
import EventKit
import Foundation
import UserNotifications

/// Gathers what the device knows, asks the planner what to suggest, and hands the
/// answer to the notification center. Nothing here can show a permission prompt.
@MainActor
enum SuggestionScheduler {
    static let idPrefix = SuggestionDeliveries.idPrefix
    static let categoryId = "SENKO_SUGGESTION"
    static let stopActionId = "STOP_SUGGESTION"

    static func identifier(for suggestion: PlannedSuggestion) -> String {
        SuggestionDeliveries.identifier(for: suggestion)
    }

    // One run at a time. Replans and cancels made while a run is in flight wait for it; any number of replan
    // requests made meanwhile collapse into one more run, and cancels run before it.
    private static var worker: Task<Void, Never>?
    private static var replanRequested = false
    private static var cancelRequests: [SuggestionKind?] = []

    /// Rebuilds the pending suggestions from the current state of the device.
    static func replan() async {
        replanRequested = true
        await drain()
    }

    /// Removes pending suggestions of one kind, or all of them.
    static func cancel(_ kind: SuggestionKind?) async {
        cancelRequests.append(kind)
        await drain()
    }

    /// Runs the queued work unless a run is already in flight, in which case it waits for that run,
    /// which picks the new request up before it finishes.
    private static func drain() async {
        if let worker {
            await worker.value
            return
        }
        let task = Task { @MainActor in
            while true {
                if !cancelRequests.isEmpty {
                    await performCancel(cancelRequests.removeFirst())
                } else if replanRequested {
                    replanRequested = false
                    await performReplan()
                } else {
                    break
                }
            }
            worker = nil
        }
        worker = task
        await task.value
    }

    private static func performReplan() async {
        let settings = SuggestionSettings()
        let center = UNUserNotificationCenter.current()
        let authorized = await isAuthorized()
        guard settings.enabled, authorized else {
            await performCancel(nil)
            return
        }
        let now = Date()
        let calendar = Calendar.current
        let pendingIds = await removePending(kind: nil)
        let recorded = SuggestionDeliveries.record(settings.history, planned: settings.planned, pendingIds: pendingIds,
                                                   now: now, authorized: authorized)
        settings.history = SuggestionPlanner.settle(recorded, now: now)
        settings.planned = []

        var categories = await center.notificationCategories()
        categories = Set(categories.filter { $0.identifier != categoryId })
        categories.insert(UNNotificationCategory(
            identifier: categoryId,
            actions: [UNNotificationAction(
                identifier: stopActionId,
                title: AppLocalized("Stop these"),
                options: [],
                icon: UNNotificationActionIcon(systemImageName: "bell.slash"))],
            intentIdentifiers: []))
        center.setNotificationCategories(categories)

        var inputs = await gatherInputs(settings: settings, now: now, calendar: calendar)
        // The switches and permission may have changed during the waits above: read them again, last.
        let stillAuthorized = await isAuthorized()
        inputs.enabled = settings.enabledKinds
        guard stillAuthorized, !inputs.enabled.isEmpty else { return }
        let planned = SuggestionPlanner.plan(inputs, history: settings.history)
        var added = Set<String>()
        for request in requests(for: planned) {
            do {
                try await center.add(request)
                added.insert(request.identifier)
            } catch {}
        }
        settings.planned = planned.filter { added.contains(identifier(for: $0)) }
    }

    static func requests(for suggestions: [PlannedSuggestion]) -> [UNNotificationRequest] {
        suggestions.compactMap { suggestion in
            guard let copy = SuggestionCopy.content(for: suggestion) else { return nil }
            let content = UNMutableNotificationContent()
            content.title = copy.title
            content.body = copy.body
            content.sound = .default
            content.categoryIdentifier = categoryId
            var info: [String: Any] = [
                "suggestion": suggestion.kind.rawValue,
                "fireAt": suggestion.fireAt.timeIntervalSince1970,
            ]
            if let taskId = suggestion.taskId { info["taskId"] = taskId }
            if let sessionId = suggestion.sessionId { info["sessionId"] = sessionId }
            content.userInfo = info
            let parts = Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute, .second], from: suggestion.fireAt)
            return UNNotificationRequest(
                identifier: identifier(for: suggestion), content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))
        }
    }

    private static func performCancel(_ kind: SuggestionKind?) async {
        let settings = SuggestionSettings()
        let authorized = await isAuthorized()
        let pendingIds = await removePending(kind: kind)
        // A request that is gone and whose time has passed was shown, if notifications were allowed;
        // remember it before forgetting the plan.
        settings.history = SuggestionDeliveries.record(settings.history, planned: settings.planned, pendingIds: pendingIds,
                                                       now: Date(), authorized: authorized)
        settings.planned = settings.planned.filter { kind != nil && $0.kind != kind }
    }

    private static func isAuthorized() async -> Bool {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        return status == .authorized || status == .provisional
    }

    /// Removes the pending suggestion requests and returns the ids that were pending.
    private static func removePending(kind: SuggestionKind?) async -> Set<String> {
        let center = UNUserNotificationCenter.current()
        let prefix = kind.map { idPrefix + $0.rawValue + "." } ?? idPrefix
        let ids = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: ids)
        return Set(ids)
    }

    // MARK: Inputs

    private static func gatherInputs(settings: SuggestionSettings, now: Date, calendar: Calendar) async -> SuggestionInputs {
        let uses = TaskUseLog().uses(since: now.addingTimeInterval(-14 * 86_400))
        let tasks = SenkoHomeTask.available
        // The person's own tasks come first in `available`, so they win an id clash, as in a lookup by id.
        let taskPrompts = Dictionary(tasks.map { ($0.id, $0.prompt) }, uniquingKeysWith: { first, _ in first })
        let routines = SuggestionCandidates.routines(
            recentUses: uses, taskPrompts: taskPrompts,
            routinePrompts: Set(AutomationStore.shared.automations.map(\.prompt)), granted: { accessGranted($0) })
        let tryThis = SuggestionCandidates.tryThis(
            known: Set(taskPrompts.keys), everUsed: TaskUseLog().everUsed(), history: settings.history,
            granted: { accessGranted($0) })
        let deliveredPickUps = Set(settings.history.deliveries.filter { $0.kind == .pickUp }.compactMap(\.key))
        return SuggestionInputs(
            now: now, calendar: calendar, enabled: settings.enabledKinds,
            eventCounts: await eventCounts(now: now, calendar: calendar),
            taskUses: uses, routineCandidates: routines,
            lastChat: await lastChat(now: now, skipping: deliveredPickUps),
            lastUse: settings.ensureTryThisAnchor(now: now), tryThisCandidates: tryThis)
    }

    private static func accessGranted(_ access: TaskAccess) -> Bool {
        switch access {
        case .none: return true
        case .calendar: return EKEventStore.authorizationStatus(for: .event) == .fullAccess
        case .location:
            let status = CLLocationManager().authorizationStatus
            return status == .authorizedWhenInUse || status == .authorizedAlways
        case .contacts: return CNContactStore.authorizationStatus(for: .contacts) == .authorized
        case .homeKit: return false
        }
    }

    /// Events per day for the days the planner looks at; nil without full calendar access. One ranged query,
    /// run off the main actor, bucketed per local day.
    private static func eventCounts(now: Date, calendar: Calendar) async -> [Date: Int]? {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return nil }
        let today = calendar.startOfDay(for: now)
        let days = SuggestionPlanner.horizonDays
        guard let start = calendar.date(byAdding: .day, value: 1, to: today),
              let end = calendar.date(byAdding: .day, value: days + 1, to: today) else { return nil }
        return await Task.detached(priority: .utility) {
            let store = CalendarTool.store
            store.refreshSourcesIfNecessary()
            let events = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
            let spans = events.map { (start: $0.startDate ?? start, end: $0.endDate ?? $0.startDate ?? start) }
            return SuggestionEventCounts.perDay(spans, now: now, days: days, calendar: calendar)
        }.value
    }

    /// The most recently updated local chat within the pick-up window that ended open and has not already been nudged.
    private static func lastChat(now: Date, skipping deliveredIds: Set<String>) async -> SuggestionInputs.LastChat? {
        let cutoff = now.addingTimeInterval(-3 * 86_400)
        let sessions = await ChatStore.shared.listSessions()
            .filter { $0.remoteDeviceId == nil && $0.updatedAt >= cutoff && !deliveredIds.contains($0.id) }
            .sorted { $0.updatedAt > $1.updatedAt }
            .prefix(20)
        for session in sessions {
            let rows = await ChatStore.shared.loadMessages(sessionId: session.id)
                .filter { !$0.isInternalBridge }
                .sorted { $0.sortOrder < $1.sortOrder }
            guard let last = rows.last, last.createdAt >= cutoff else { continue }
            let messages = rows.map { row -> (isAssistant: Bool, text: String?) in
                let text = row.parts.compactMap { part -> String? in
                    if case .text(let value) = part { return value }
                    return nil
                }.joined(separator: " ")
                return (row.role == .assistant, text)
            }
            if SuggestionChatRule.endedOpen(messages: messages) {
                return .init(id: session.id, title: session.title ?? "",
                             lastMessageAt: last.createdAt, endedOpen: true)
            }
        }
        return nil
    }
}
