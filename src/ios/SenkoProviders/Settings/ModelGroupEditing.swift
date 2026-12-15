import SwiftUI

enum ModelGroupEdit {
    case name(String), strategy(RoutingStrategy), fallback(FallbackStrategy)
    case thinking(ThinkingLevel?), thinkingEnabled(Bool)
    case contextEnabled(Bool), contextValue(Int?)
    case remove(Set<String>), order([String]), add(Set<String>)

    /// SwiftUI offsets refer to the displayed list; the order event merges those IDs with the current group.
    static func reordering(displayedIDs: [String], from source: IndexSet, to destination: Int) -> Self? {
        guard !source.isEmpty, source.allSatisfy({ displayedIDs.indices.contains($0) }),
              (0...displayedIDs.count).contains(destination) else { return nil }
        var ordered = displayedIDs
        ordered.move(fromOffsets: source, toOffset: destination)
        return .order(ordered)
    }
}

@discardableResult
func editModelGroup(id: String, edit: ModelGroupEdit, read: () -> ModelGroup?,
                    write: (ModelGroup) -> Void,
                    ceiling: (ModelGroup) -> ThinkingLevel = { _ in .xhigh }) -> Bool {
    guard var group = read(), group.id == id, !id.hasPrefix("senko-managed-") else { return false }
    switch edit {
    case .name(let name): group.name = name
    case .strategy(let strategy): group.strategy = strategy
    case .fallback(let strategy): group.fallbackStrategy = strategy
    case .thinking(let level): group.defaultThinkingLevel = level.map { min($0, ceiling(group)) }
    case .thinkingEnabled(let enabled): group.defaultThinkingLevel = enabled ? .medium : nil
    case .contextEnabled(let enabled):
        if enabled { group.contextLimitTokens = group.lastContextLimitTokens ?? 128_000 }
        else {
            if let current = group.contextLimitTokens { group.lastContextLimitTokens = current }
            group.contextLimitTokens = nil
        }
    case .contextValue(let value):
        group.contextLimitTokens = value
        if let value { group.lastContextLimitTokens = value }
    case .remove(let ids):
        group.memberEntryIds.removeAll { ids.contains($0) }
        if let current = group.defaultThinkingLevel { group.defaultThinkingLevel = min(current, ceiling(group)) }
    case .order(let ids):
        let present = Set(group.memberEntryIds)
        var seen = Set<String>()
        group.memberEntryIds = (ids + group.memberEntryIds).filter { present.contains($0) && seen.insert($0).inserted }
    case .add(let ids):
        let present = Set(group.memberEntryIds)
        group.memberEntryIds.append(contentsOf: ids.subtracting(present).sorted())
    }
    write(group)
    return true
}

struct GroupThinkingPresentation {
    let ceiling: ThinkingLevel
    let levels: [ThinkingLevel]

    init(group: ModelGroup, entry: (String) -> ModelEntry?) {
        let members = group.memberEntryIds.compactMap(entry).filter { $0.effectiveMaxThinkingLevel != .off }
        let ceiling = members.map(\.effectiveMaxThinkingLevel).max() ?? .xhigh
        self.ceiling = ceiling
        let offered = Set(members.flatMap(\.selectableThinkingLevels)).filter { $0 != .off && $0 <= ceiling }.sorted()
        levels = offered.isEmpty ? ThinkingLevel.allCases.filter { $0 != .off && $0 <= ceiling } : offered
    }

    func selection(_ stored: ThinkingLevel) -> ThinkingLevel {
        levels.contains(stored) ? stored : levels.last(where: { $0 <= stored }) ?? levels.first ?? stored
    }
}

enum GroupContext {
    static let stops = [32_000, 64_000, 128_000, 200_000, 400_000, 1_000_000, Int.max]
    static func index(_ tokens: Int?) -> Int {
        guard let tokens else { return 6 }
        return stops.lastIndex(where: { $0 <= tokens }) ?? 0
    }
    static func value(_ index: Double) -> Int { stops[Int(min(6, max(0, index.rounded())))] }
    static func label(_ tokens: Int?) -> String {
        guard let tokens, tokens != Int.max else { return AppLocalized("Unlimited") }
        return tokens == 1_000_000 ? "1M" : "\(tokens / 1000)K"
    }
}
