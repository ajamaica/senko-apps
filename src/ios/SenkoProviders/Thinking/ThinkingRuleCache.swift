import Foundation

final class ThinkingRuleCache: @unchecked Sendable {
    static let shared = ThinkingRuleCache()
    private let lock = NSLock()
    private var values: [String: [ThinkingRule]] = [:]
    func rules(for instanceId: String) -> [ThinkingRule] {
        lock.lock(); defer { lock.unlock() }
        return values[instanceId] ?? []
    }
    func set(_ rules: [ThinkingRule], for instanceId: String) {
        lock.lock(); defer { lock.unlock() }
        values[instanceId] = rules.isEmpty ? nil : rules
    }
    func replaceAll(_ map: [String: [ThinkingRule]]) {
        lock.lock(); defer { lock.unlock() }
        values = map.filter { !$0.value.isEmpty }
    }
}
