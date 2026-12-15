import Foundation

/// Snapshot differences schedule uploads. Only explicit user deletion paths
/// may schedule deletes; an absent row can also mean an incomplete sync read.
struct ProviderSyncDirtyPlan {
    enum Kind: String {
        case instance = "ProviderInstanceV3"
        case entry = "ProviderModelEntryV3"
        case group = "ProviderModelGroupV3"
    }

    struct Record: Equatable, Hashable {
        let kind: Kind
        let id: String
    }

    let upserts: [Record]
    let absent: [Record]

    init(prior: ProviderConfig?, current: ProviderConfig) {
        var uploads: [Record] = [], omissions: [Record] = []
        func collect<Value: Equatable>(_ kind: Kind, before: [Value]?, after: [Value],
                                       identity: (Value) -> String, refreshAll: Bool = false) {
            func index(_ values: [Value]) -> [String: Value] {
                Dictionary(values.map { (identity($0), $0) }, uniquingKeysWith: { _, last in last })
            }
            let old = index(before ?? []), new = index(after)
            // One operation per persisted identity, in a reproducible order.
            uploads += new.keys.sorted().filter { refreshAll || old[$0] != new[$0] }
                .map { Record(kind: kind, id: $0) }
            omissions += old.keys.filter { new[$0] == nil }.sorted()
                .map { Record(kind: kind, id: $0) }
        }
        // Position is stored separately from instance fields. Any order change
        // must upload every remaining instance with its new persisted position.
        collect(.instance, before: prior?.instances, after: current.instances,
                identity: { $0.id }, refreshAll: prior.map { $0.instances.map(\.id) != current.instances.map(\.id) } ?? false)
        collect(.entry, before: prior?.modelEntries, after: current.modelEntries, identity: { $0.uuid })
        collect(.group, before: prior?.modelGroups, after: current.modelGroups, identity: { $0.id })
        upserts = uploads
        absent = omissions
    }
}
