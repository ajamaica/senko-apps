import Foundation

/// What a tap on a suggestion notification, or its "Stop these" action, should do.
enum SuggestionRoute: Equatable {
    case sendNewChat(prompt: String)
    case draftNewChat(prompt: String)
    case openSession(id: String)
    case routineEditor(name: String, prompt: String)
    case home
    case stop(SuggestionKind)
}

enum SuggestionRouter {
    /// Nil when the notification is not a suggestion. A task or chat that is gone routes home.
    @MainActor
    static func route(userInfo: [AnyHashable: Any], actionId: String,
                      taskExists: (String) -> SenkoHomeTask?, sessionExists: (String) -> Bool,
                      timeZone: TimeZone = .current) -> SuggestionRoute? {
        guard let raw = userInfo["suggestion"] as? String, let kind = SuggestionKind(rawValue: raw) else { return nil }
        if actionId == SuggestionScheduler.stopActionId { return .stop(kind) }
        switch kind {
        case .tomorrowBrief:
            let fireAt = (userInfo["fireAt"] as? TimeInterval).map { Date(timeIntervalSince1970: $0) } ?? Date()
            return .sendNewChat(prompt: SuggestionCopy.briefPrompt(fireAt: fireAt, timeZone: timeZone))
        case .tryThis:
            guard let id = userInfo["taskId"] as? String, let task = taskExists(id) else { return .home }
            return .draftNewChat(prompt: task.prompt)
        case .pickUp:
            guard let id = userInfo["sessionId"] as? String, sessionExists(id) else { return .home }
            return .openSession(id: id)
        case .makeRoutine:
            guard let id = userInfo["taskId"] as? String, let task = taskExists(id) else { return .home }
            return .routineEditor(name: task.title, prompt: task.prompt)
        }
    }
}
