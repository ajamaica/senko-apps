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
}
