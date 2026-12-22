import Foundation

/// What a tap on a suggestion notification, or its "Stop these" or "Not useful" action, should do.
enum SuggestionRoute: Equatable {
    case sendNewChat(prompt: String)
    case draftNewChat(prompt: String)
    case openSession(id: String)
    case routineEditor(name: String, prompt: String)
    case home
    case stop(SuggestionKind)
    case decline(topic: String)
}

enum SuggestionRouter {
    /// Nil when the notification is not a suggestion. A task or chat that is gone routes home.
    @MainActor
    static func route(userInfo: [AnyHashable: Any], actionId: String,
                      taskExists: (String) -> SenkoHomeTask?, sessionExists: (String) -> Bool,
                      timeZone: TimeZone = .current) -> SuggestionRoute? {
        guard let raw = userInfo["suggestion"] as? String, let kind = SuggestionKind(rawValue: raw) else { return nil }
        if actionId == SuggestionScheduler.stopActionId { return .stop(kind) }
        if actionId == SuggestionScheduler.declineActionId {
            return (userInfo["topic"] as? String).map { .decline(topic: $0) }
        }
        switch kind {
        case .followUp:
            // A draft, never sent: the person reads what Senko would do first.
            guard let prompt = userInfo["prompt"] as? String, !prompt.isEmpty else { return .home }
            return .draftNewChat(prompt: prompt)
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
