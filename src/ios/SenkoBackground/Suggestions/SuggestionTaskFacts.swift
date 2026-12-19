import Foundation

/// What a task needs the person to have granted before it can work.
enum TaskAccess: Equatable {
    case none, calendar, location, contacts, homeKit
}

/// Per-task facts the suggestion planner reads. A lookup by Explore task id, so
/// `SenkoHomeTask` (shared with the widget and Watch) stays unchanged.
enum SuggestionTaskFacts {
    private static let access: [String: TaskAccess] = [
        "agenda": .calendar, "event": .calendar,
        "weather": .location, "location": .location,
        "contacts": .contacts,
        "home": .homeKit, "scene": .homeKit,
    ]

    private static let unattendedIds: Set<String> = ["agenda", "weather", "location", "device"]

    static func access(for taskId: String) -> TaskAccess {
        access[taskId] ?? .none
    }

    /// Whether the task can run on its own, without the person present.
    /// Custom tasks are assumed unattended.
    static func unattended(_ taskId: String) -> Bool {
        taskId.hasPrefix(SenkoCustomTask.idPrefix) || unattendedIds.contains(taskId)
    }

    /// Order in which "try this" offers tasks the person has not used yet.
    static let tryThisOrder: [String] = [
        "agenda", "weather", "web", "research", "flappy", "translate", "rewrite",
    ]

    private static let calendarWriteWords = [
        "add ", "create ", "schedule a ", "schedule an ", "book ", "move ", "cancel ", "delete ", "remove ", "edit ", "update ", "reschedule ",
    ]

    /// Maps a short manual user prompt to an unattended task id so repeated natural-language asks
    /// (not only Home chip taps) can qualify for "Offer routines".
    static func inferredRoutineTaskId(fromUserPrompt prompt: String, customPrompts: [(id: String, prompt: String)] = []) -> String? {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 160 else { return nil }
        for custom in customPrompts where custom.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
            .caseInsensitiveCompare(trimmed) == .orderedSame {
            return custom.id
        }
        let lower = trimmed.lowercased()
        if lower.contains("weather") || lower.contains("forecast") || lower.contains("temperature outside") {
            return "weather"
        }
        if (lower.contains("calendar") || lower.contains("schedule") || lower.contains("agenda")
            || lower.contains("events") || lower.contains("meetings")),
           !calendarWriteWords.contains(where: { lower.contains($0) }) {
            return "agenda"
        }
        if lower.contains("where am i") || lower.contains("my location") || lower.contains("current location") {
            return "location"
        }
        if lower.contains("battery") || lower.contains("device info") || lower.contains("storage") || lower.contains("free space") {
            return "device"
        }
        return nil
    }
}
