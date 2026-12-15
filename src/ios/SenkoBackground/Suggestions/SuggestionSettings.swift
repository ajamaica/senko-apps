import Foundation

/// The person's choices for suggestions, plus what the scheduler remembers between runs.
/// Off until the person turns it on.
struct SuggestionSettings {
    private static let enabledKey = "suggestionsEnabled"
    private static let historyKey = "suggestionHistoryV1"
    private static let plannedKey = "suggestionPlannedV1"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var enabled: Bool {
        get { defaults.bool(forKey: Self.enabledKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.enabledKey) }
    }

    private static func key(_ kind: SuggestionKind) -> String { "suggestionKind.\(kind.rawValue)" }

    /// Each type is on once suggestions are, until the person turns it off.
    func isOn(_ kind: SuggestionKind) -> Bool {
        defaults.object(forKey: Self.key(kind)) as? Bool ?? true
    }

    func set(_ kind: SuggestionKind, on: Bool) {
        defaults.set(on, forKey: Self.key(kind))
    }

    /// Empty when the master switch is off.
    var enabledKinds: Set<SuggestionKind> {
        guard enabled else { return [] }
        return Set(SuggestionKind.allCases.filter { isOn($0) })
    }

    var history: SuggestionHistory {
        get { load(SuggestionHistory.self, key: Self.historyKey) ?? SuggestionHistory() }
        nonmutating set { store(newValue, key: Self.historyKey) }
    }

    /// What was last handed to the notification center, so a later run can tell which ones fired.
    var planned: [PlannedSuggestion] {
        get { load([PlannedSuggestion].self, key: Self.plannedKey) ?? [] }
        nonmutating set { store(newValue, key: Self.plannedKey) }
    }

    private func load<T: Decodable>(_ type: T.Type, key: String) -> T? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    private func store<T: Encodable>(_ value: T, key: String) {
        defaults.set(try? JSONEncoder().encode(value), forKey: key)
    }
}
