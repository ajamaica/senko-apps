import Foundation

/// Which planned suggestions count as shown. The notification center does not say what it delivered, so a
/// planned request that is no longer pending once its time has passed is taken as shown.
enum SuggestionDeliveries {
    static let idPrefix = "senko.suggestion."

    /// The notification request id of a planned suggestion, with the fire time in whole seconds.
    static func identifier(for suggestion: PlannedSuggestion) -> String {
        idPrefix + suggestion.kind.rawValue + "." + String(SuggestionHistory.wholeSeconds(suggestion.fireAt))
    }

    /// Appends a delivery for each planned suggestion that is no longer pending and whose time has passed.
    /// Without notification permission nothing was shown, so nothing is recorded.
    static func record(_ history: SuggestionHistory, planned: [PlannedSuggestion], pendingIds: Set<String>,
                       now: Date, authorized: Bool) -> SuggestionHistory {
        guard authorized else { return history }
        var result = history
        for suggestion in planned
        where suggestion.fireAt <= now && !pendingIds.contains(identifier(for: suggestion)) {
            guard !result.contains(kind: suggestion.kind, fireAt: suggestion.fireAt) else { continue }
            result.deliveries.append(.init(
                kind: suggestion.kind, fireAt: suggestion.fireAt,
                key: SuggestionHistory.key(kind: suggestion.kind, taskId: suggestion.taskId, sessionId: suggestion.sessionId,
                                           topic: suggestion.followUp?.topic)))
        }
        return result
    }
}
