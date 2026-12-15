import Foundation

/// One incoming alias batch produces a complete map and, only when references
/// change, a replacement config. The owner publishes and persists those values.
struct ProviderAliasLearning {
    let aliases: [String: String]
    let normalizedConfig: ProviderConfig?
    let changes: [String]

    init?(pairs: [String: String], aliases: [String: String], config: ProviderConfig) {
        let changed = pairs.filter { aliases[$0.key] != $0.value }.sorted { $0.key < $1.key }
        guard !changed.isEmpty else { return nil }
        self.aliases = aliases.merging(pairs, uniquingKeysWith: { _, incoming in incoming })
        changes = changed.map { "\($0.key.prefix(8))→\($0.value)" }
        var updated = config
        normalizedConfig = ProviderConfigReferenceTransforms.normalize(&updated, aliases: self.aliases) ? updated : nil
    }

    var persistedJSON: String {
        (try? JSONEncoder().encode(aliases)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }
}
