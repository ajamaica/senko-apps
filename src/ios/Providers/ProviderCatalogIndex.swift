import Foundation

/// One stored config snapshot. The owner discards it after any config mutation;
/// external voice catalogs, release ranks and learned aliases remain live.
final class ProviderCatalogIndex {
    let references: References
    let instances: [String: ProviderInstance]
    let groups: [String: ModelGroup]
    let entriesByProvider: [String: [ModelEntry]]
    private let config: ProviderConfig

    init(_ config: ProviderConfig) {
        self.config = config
        references = References(config.modelEntries)
        instances = Dictionary(config.instances.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        groups = Dictionary(config.modelGroups.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        entriesByProvider = Dictionary(grouping: config.modelEntries, by: \.providerInstanceId)
    }

    /// Flat display order is independent of release ranking. Compute it only
    /// when requested, retaining input order for ties and orphaned entries.
    lazy var modelEntries: [ModelEntry] = {
        let ordered = config.instances.sorted { $0.createdAt < $1.createdAt }
        let ranks = Dictionary(ordered.enumerated().map { ($0.element.id, $0.offset) },
                               uniquingKeysWith: { _, last in last })
        return config.modelEntries.sorted {
            let lhs = ranks[$0.providerInstanceId] ?? Int.max
            let rhs = ranks[$1.providerInstanceId] ?? Int.max
            return lhs == rhs ? $0.baseModel.id < $1.baseModel.id : lhs < rhs
        }
    }()

    /// Positions keep duplicate policy explicit without copying each entry into
    /// three maps. Resolve precedence is composite, UUID, alias, then colon.
    struct References {
        private let entries: [ModelEntry]
        private var composite: [String: Int] = [:]
        private var uuid: [String: Int] = [:]
        private var colon: [String: Int] = [:]

        init(_ entries: [ModelEntry]) {
            self.entries = entries
            for (position, entry) in entries.enumerated() {
                if composite[entry.id] == nil { composite[entry.id] = position }
                if uuid[entry.uuid] == nil { uuid[entry.uuid] = position }
                if colon[entry.legacyColonCompositeKey] == nil { colon[entry.legacyColonCompositeKey] = position }
            }
        }

        func resolve(_ reference: String, aliases: [String: String]) -> ModelEntry? {
            let position = composite[reference] ?? uuid[reference]
                ?? aliases[reference].flatMap { composite[$0] } ?? colon[reference]
            return position.map { entries[$0] }
        }
    }
}
