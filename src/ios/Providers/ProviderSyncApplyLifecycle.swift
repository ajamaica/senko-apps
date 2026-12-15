import Foundation

/// Prepare the inbound effects without publishing, persisting, or scheduling IO.
struct ProviderSyncApplyPlan {
    let config: ProviderConfig
    let prunedEntryIDs: [String]
    let refreshInstances: [ProviderInstance]

    init?(incoming: ProviderConfig, current: ProviderConfig) {
        let priorProviders = Set(current.instances.map(\.id))
        let priorPopulated = Set(current.modelEntries.map(\.providerInstanceId))
        let incomingPopulated = Set(incoming.modelEntries.map(\.providerInstanceId))
        let refresh = incoming.instances.filter {
            !incomingPopulated.contains($0.id) &&
                (!priorProviders.contains($0.id) || !priorPopulated.contains($0.id))
        }
        let result = ProviderConfigReferenceTransforms.deduplicate(incoming)
        guard result.config != current || !result.prunedEntryIds.isEmpty || !refresh.isEmpty else { return nil }
        config = result.config
        prunedEntryIDs = result.prunedEntryIds
        refreshInstances = refresh
    }

    var summary: String {
        let members = config.modelGroups.reduce(0) { $0 + $1.memberEntryIds.count }
        return "[v3sync] applyMergedConfigFromSync: instances=\(config.instances.count) entries=\(config.modelEntries.count) groups=\(config.modelGroups.count) groupMembers=\(members) prunedDup=\(prunedEntryIDs.count)"
    }
    var pruningMessage: String? {
        guard !prunedEntryIDs.isEmpty else { return nil }
        return "[ModelList] applyMergedConfigFromSync: collapsed \(prunedEntryIDs.count) cross-device duplicate entry/entries; rewrote group refs to representatives"
    }
    var refreshMessage: String? {
        guard !refreshInstances.isEmpty else { return nil }
        return "[ModelList] applyMergedConfigFromSync: \(refreshInstances.count) instance(s) have empty model lists, scheduling refresh"
    }
}

/// Latest inbound arrival owns the queued snapshot, including no-op arrivals.
/// Retry identity also rejects callbacks already enqueued before cancellation.
@MainActor
final class ProviderSyncApplyLifecycle {
    final class Retry: Sendable {}
    enum Decision {
        case unchanged
        case apply(ProviderSyncApplyPlan)
        /// nil means an existing retry already owns the latest pending snapshot.
        case deferred(Retry?)
    }
    private var pending: ProviderConfig?
    private var scheduled: Retry?

    func receive(_ incoming: ProviderConfig, current: ProviderConfig, deferApply: Bool) -> Decision {
        guard let plan = ProviderSyncApplyPlan(incoming: incoming, current: current) else {
            clear()
            return .unchanged
        }
        guard deferApply else {
            clear()
            return .apply(plan)
        }
        pending = incoming
        guard scheduled == nil else { return .deferred(nil) }
        let retry = Retry()
        scheduled = retry
        return .deferred(retry)
    }

    func retry(_ retry: Retry, current: ProviderConfig, deferApply: Bool) -> Decision? {
        guard scheduled === retry, let incoming = pending else { return nil }
        clear()
        // Recompute against the current config, as providers and catalogs may
        // have changed while the application was waiting for a quiet frame.
        return receive(incoming, current: current, deferApply: deferApply)
    }

    private func clear() {
        pending = nil
        scheduled = nil
    }

    static func shouldDefer(isActive: Bool, now: Date, lastForeground: Date, tracking: Bool) -> Bool {
        isActive && (now.timeIntervalSince(lastForeground) < 1.5 || tracking)
    }
}
