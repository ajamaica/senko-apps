import Foundation

/// One load owns its response until a mutation, DB change, or newer load occurs.
/// Metadata is staged with the config so rejected reads have no publish effects.
@MainActor
final class ProviderConfigLoadLifecycle {
    struct Policy: Equatable {
        let enabled: Bool
        let migrated: Bool
    }

    struct Metadata {
        let rules: [String: [ThinkingRule]]
        let aliases: [String: String]?
    }

    struct Database {
        let isEmpty: () async -> Bool
        let config: () async -> ProviderConfig
        let metadata: () async -> Metadata
    }

    enum Source {
        case retained
        case json(ProviderConfig)
        case database(ProviderConfig)
    }

    struct Read {
        let source: Source
        let metadata: Metadata?
        let stampMigration: Bool
        fileprivate let request: Request
    }

    fileprivate final class Request {}
    private var active: Request?

    func invalidate() { active = nil }

    /// Check once more in the caller's commit turn; a returned value alone does
    /// not grant permission to publish after another task changed the store.
    func accept(_ read: Read) -> Bool {
        guard active === read.request, !Task.isCancelled else { return false }
        active = nil
        return true
    }

    func read(adopting: Bool, database: Database?, policy: () -> Policy,
              waitForWrites: () async -> Void, json: () -> ProviderConfig?) async -> Read? {
        let request = Request()
        active = request
        func ownsResponse() -> Bool { active === request && !Task.isCancelled }
        guard ownsResponse() else { return nil }
        await waitForWrites()
        guard ownsResponse() else { return nil }

        let metadata = adopting ? await database?.metadata() : nil
        guard ownsResponse() else { return nil }
        let selectedPolicy = policy()
        var authoritative = false
        if let database, selectedPolicy.enabled {
            authoritative = selectedPolicy.migrated
            if !authoritative { authoritative = !(await database.isEmpty()) }
        }
        guard ownsResponse(), policy() == selectedPolicy else { return nil }
        if let database, authoritative {
            let config = await database.config()
            guard ownsResponse(), policy() == selectedPolicy else { return nil }
            return Read(source: .database(config), metadata: metadata,
                        stampMigration: adopting && !selectedPolicy.migrated, request: request)
        }
        if adopting {
            return Read(source: .retained, metadata: metadata, stampMigration: false, request: request)
        }
        // Failed JSON reads are not empty snapshots. Retain the existing store.
        guard let config = json() else { return nil }
        return Read(source: .json(config), metadata: nil, stampMigration: false, request: request)
    }

    /// Complete reference repair before publishing; UUID aliases retain their
    /// historical last-row-wins precedence over the persisted alias map.
    struct Adoption {
        let config: ProviderConfig
        let aliases: [String: String]
        let normalized: Bool
        let prunedEntryIDs: [String]

        init(_ fresh: ProviderConfig, aliases persisted: [String: String]) {
            let deduped = ProviderConfigReferenceTransforms.deduplicate(fresh)
            var config = deduped.config
            var aliases = persisted
            for entry in config.modelEntries where entry.uuid != entry.compositeKey {
                aliases[entry.uuid] = entry.compositeKey
            }
            normalized = ProviderConfigReferenceTransforms.normalize(&config, aliases: aliases)
            self.config = config
            self.aliases = aliases
            prunedEntryIDs = deduped.prunedEntryIds
        }
    }
}
