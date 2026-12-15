import Foundation

/// The words of a suggestion notification.
enum SuggestionCopy {
    /// Sent to the model when the person taps the tomorrow brief. Names the day after `fireAt` with its date,
    /// so a tap the next morning still asks about the right day. Gregorian in `timeZone`. Not localized.
    static func briefPrompt(fireAt: Date, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let day = calendar.date(byAdding: .day, value: 1, to: fireAt) ?? fireAt
        let parts = calendar.dateComponents([.year, .month, .day, .weekday], from: day)
        let names = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
        let weekday = names[((parts.weekday ?? 1) - 1 + 7) % 7]
        let date = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        return "Prepare a short brief of my calendar events for \(weekday), \(date): times, places, and anything I should get ready."
    }

    /// Nil when the task the suggestion names no longer exists.
    static func content(for suggestion: PlannedSuggestion) -> (title: String, body: String)? {
        switch suggestion.kind {
        case .tomorrowBrief:
            let count = suggestion.eventCount ?? 0
            return (AppLocalized("Tomorrow"), AppLocalized("\(count) things on tomorrow. Want a brief?"))
        case .makeRoutine:
            guard let name = taskTitle(suggestion.taskId) else { return nil }
            return (AppLocalized("Senko"), AppLocalized("You often ask for “\(name)”. Want it done for you?"))
        case .pickUp:
            let title = suggestion.sessionTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return (title.isEmpty ? AppLocalized("Senko") : title, AppLocalized("Pick up where you left off?"))
        case .tryThis:
            guard let name = taskTitle(suggestion.taskId) else { return nil }
            return (AppLocalized("Senko"), AppLocalized("Want to try “\(name)”?"))
        }
    }

    private static func taskTitle(_ id: String?) -> String? {
        guard let id else { return nil }
        return SenkoHomeTask.available.first { $0.id == id }?.title
    }
}
