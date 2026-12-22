import Combine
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
    static let followUpCategoryId = "SENKO_FOLLOW_UP"
    static let declineActionId = "DECLINE_SUGGESTION"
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
        _ = watching
        replanRequested = true
        await drain()
    }

    /// Replans when a note changes or a chat is locked or unlocked, so nothing stays queued about something the
    /// person removed or made private.
    private static let watching: [AnyCancellable] = [
        NotificationCenter.default.publisher(for: .memoryFilesDidChange).map { _ in () }.eraseToAnyPublisher(),
        SessionLockStore.shared.$lockedSessionIds.dropFirst().map { _ in () }.eraseToAnyPublisher(),
    ].map { changes in
        changes.debounce(for: .milliseconds(300), scheduler: DispatchQueue.main)
            .sink { Task { @MainActor in await replan() } }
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
        categories = Set(categories.filter { $0.identifier != categoryId && $0.identifier != followUpCategoryId })
        let stop = UNNotificationAction(identifier: stopActionId, title: AppLocalized("Stop these"), options: [],
                                        icon: UNNotificationActionIcon(systemImageName: "bell.slash"))
        let decline = UNNotificationAction(identifier: declineActionId, title: AppLocalized("Not useful"), options: [],
                                           icon: UNNotificationActionIcon(systemImageName: "hand.thumbsdown"))
        categories.insert(UNNotificationCategory(identifier: categoryId, actions: [stop], intentIdentifiers: []))
        // The words come from a chat: with previews hidden, the lock screen says only that Senko has a suggestion.
        categories.insert(UNNotificationCategory(
            identifier: followUpCategoryId, actions: [decline, stop], intentIdentifiers: [],
            hiddenPreviewsBodyPlaceholder: AppLocalized("Senko has a suggestion"), options: []))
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
            content.categoryIdentifier = suggestion.kind == .followUp ? followUpCategoryId : categoryId
            var info: [String: Any] = [
                "suggestion": suggestion.kind.rawValue,
                "fireAt": suggestion.fireAt.timeIntervalSince1970,
            ]
            if let taskId = suggestion.taskId { info["taskId"] = taskId }
            if let sessionId = suggestion.sessionId { info["sessionId"] = sessionId }
            if let followUp = suggestion.followUp {
                info["topic"] = followUp.topic
                info["prompt"] = followUp.prompt
            }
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
        return SuggestionInputs(
            now: now, calendar: calendar, enabled: settings.enabledKinds,
            eventCounts: await eventCounts(now: now, calendar: calendar),
            taskUses: uses, routineCandidates: routines,
            followUps: await followUps(now: now))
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

    /// The follow-ups that still hold. One whose note was removed or edited, whose chat is gone or locked, or whose
    /// time is long past is forgotten for good. With the app itself locked, none is shown: its words come from a chat.
    private static func followUps(now: Date) async -> [SuggestionFollowUp] {
        let store = SuggestionFollowUpStore()
        let waiting = store.all
        guard !waiting.isEmpty else { return [] }
        let lock = SessionLockStore.shared
        guard !lock.appLockEnabled else { return [] }
        let chats = Set(await ChatStore.shared.listSessions().map(\.id))
        // No chats at all reads as storage that is not ready, not as every chat deleted.
        guard !chats.isEmpty else { return [] }
        let root = AIChatViewModel.senkoMemoryPersistentDir
        var logs: [String: String] = [:]
        for name in Set(waiting.map(\.noteFile)) {
            logs[name] = GuestFolderFile.text(at: root.appendingPathComponent(name)) ?? ""
        }
        let valid = SuggestionFollowUpRule.valid(
            waiting.filter { now.timeIntervalSince($0.fireAt) < 86_400 },
            noteExists: { SuggestionFollowUpRule.log(logs[$0.noteFile] ?? "", holds: $0.note) },
            chatOpen: { chats.contains($0) && !lock.isLocked($0) })
        // One saved during the wait above is kept: only what was checked is dropped.
        let dropped = waiting.filter { !valid.contains($0) }
        if !dropped.isEmpty { store.all = store.all.filter { !dropped.contains($0) } }
        return valid
    }
}
