import Foundation

/// Records which Explore tasks the person starts. Recent uses (14 days) feed the
/// routine suggestion; the ever-used set feeds "try this".
struct TaskUseLog {
    private static let usesKey = "homeTaskUsesV1"
    private static let everUsedKey = "homeTaskEverUsedV1"
    private static let retention: TimeInterval = 14 * 86_400

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func record(_ taskId: String, at date: Date = .now) {
        var stored = load()
        stored[taskId, default: []].append(date.timeIntervalSince1970)
        let cutoff = date.timeIntervalSince1970 - Self.retention
        stored = stored.compactMapValues { times in
            let kept = times.filter { $0 >= cutoff }
            return kept.isEmpty ? nil : kept
        }
        defaults.set(stored, forKey: Self.usesKey)
        var ever = Set(defaults.stringArray(forKey: Self.everUsedKey) ?? [])
        ever.insert(taskId)
        defaults.set(Array(ever).sorted(), forKey: Self.everUsedKey)
    }

    func uses(since: Date) -> [String: [Date]] {
        let floor = since.timeIntervalSince1970
        var result: [String: [Date]] = [:]
        for (id, times) in load() {
            let dates = times.filter { $0 >= floor }.sorted().map { Date(timeIntervalSince1970: $0) }
            if !dates.isEmpty { result[id] = dates }
        }
        return result
    }

    func everUsed() -> Set<String> {
        Set(defaults.stringArray(forKey: Self.everUsedKey) ?? [])
    }

    private func load() -> [String: [TimeInterval]] {
        defaults.dictionary(forKey: Self.usesKey) as? [String: [TimeInterval]] ?? [:]
    }
}
