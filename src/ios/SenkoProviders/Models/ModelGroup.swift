import Foundation

enum RoutingStrategy: String, Codable, Sendable {
    case fallback
    case loadBalance
}

enum FallbackStrategy: String, Codable, Sendable {
    case limited
    case always
}

/// Persisted routing choices and membership history, without applying edit policy.
struct ModelGroup: Identifiable, Codable, Hashable, Sendable {
    let id: String
    var name: String
    var memberEntryIds: [String]
    var strategy: RoutingStrategy
    var fallbackStrategy: FallbackStrategy
    var defaultThinkingLevel: ThinkingLevel?
    var contextLimitTokens: Int?
    var lastContextLimitTokens: Int?
    var addedMembers: [String: Date]
    var removedMembers: [String: Date]

    init(id: String = UUID().uuidString, name: String, memberEntryIds: [String],
         strategy: RoutingStrategy = .fallback, fallbackStrategy: FallbackStrategy = .limited,
         defaultThinkingLevel: ThinkingLevel? = nil, contextLimitTokens: Int? = nil,
         lastContextLimitTokens: Int? = nil, addedMembers: [String: Date] = [:],
         removedMembers: [String: Date] = [:]) {
        self.id = id
        self.name = name
        self.memberEntryIds = memberEntryIds
        self.strategy = strategy
        self.fallbackStrategy = fallbackStrategy
        self.defaultThinkingLevel = defaultThinkingLevel
        self.contextLimitTokens = contextLimitTokens
        self.lastContextLimitTokens = lastContextLimitTokens
        self.addedMembers = addedMembers
        self.removedMembers = removedMembers
    }

    init(from decoder: Decoder) throws {
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        id = try saved.decode(String.self, forKey: .id)
        name = try saved.decode(String.self, forKey: .name)
        memberEntryIds = try saved.decode([String].self, forKey: .memberEntryIds)
        strategy = try saved.decode(RoutingStrategy.self, forKey: .strategy)
        fallbackStrategy = try saved.decodeIfPresent(FallbackStrategy.self, forKey: .fallbackStrategy) ?? .limited
        defaultThinkingLevel = try saved.decodeIfPresent(String.self, forKey: .defaultThinkingLevel).map(ThinkingLevel.decoded)
        contextLimitTokens = try saved.decodeIfPresent(Int.self, forKey: .contextLimitTokens)
        lastContextLimitTokens = try saved.decodeIfPresent(Int.self, forKey: .lastContextLimitTokens)
        addedMembers = try saved.decodeIfPresent([String: Date].self, forKey: .addedMembers) ?? [:]
        removedMembers = try saved.decodeIfPresent([String: Date].self, forKey: .removedMembers) ?? [:]
    }
}
