import Foundation

/// The person's choices for suggestions, plus what the scheduler remembers between runs.
/// Off until the person turns it on.
struct SuggestionSettings {
    private static let enabledKey = "suggestionsEnabled"
    private static let historyKey = "suggestionHistoryV1"
    private static let plannedKey = "suggestionPlannedV1"
    private static let tryThisAnchorKey = "suggestionTryThisAnchorV1"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var enabled: Bool {
        get { defaults.bool(forKey: Self.enabledKey) }
        nonmutating set {
            defaults.set(newValue, forKey: Self.enabledKey)
            if newValue, tryThisAnchor == nil {
                tryThisAnchor = Date()
            }
        }
    }

    /// Stable timestamp used to schedule the first "try this" idea so opening the app never pushes it out forever.
    var tryThisAnchor: Date? {
        get {
            guard defaults.object(forKey: Self.tryThisAnchorKey) != nil else { return nil }
            return Date(timeIntervalSince1970: defaults.double(forKey: Self.tryThisAnchorKey))
        }
        nonmutating set {
            if let newValue {
                defaults.set(newValue.timeIntervalSince1970, forKey: Self.tryThisAnchorKey)
            } else {
                defaults.removeObject(forKey: Self.tryThisAnchorKey)
            }
        }
    }

    /// Returns the stored anchor or persists `now` once so later replans keep the same baseline.
    @discardableResult
    func ensureTryThisAnchor(now: Date = .now) -> Date {
        if let existing = tryThisAnchor { return existing }
        tryThisAnchor = now
        return now
    }

    /// Clears any miss streak and 30-day pause when the person explicitly turns suggestions (or one kind) back on.
    func clearPause(for kind: SuggestionKind? = nil) {
        var current = history
        let keys = kind.map { [$0.rawValue] } ?? SuggestionKind.allCases.map(\.rawValue)
        var changed = false
        for raw in keys {
            if current.misses.removeValue(forKey: raw) != nil { changed = true }
            if current.pausedUntil.removeValue(forKey: raw) != nil { changed = true }
        }
        if changed { history = current }
    }

    /// Earliest planned suggestion still ahead of `now`.
    func nextPlanned(after now: Date = .now) -> PlannedSuggestion? {
        planned.filter { $0.fireAt > now }.min { $0.fireAt < $1.fireAt }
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
