import Foundation

@MainActor
enum ModelGroupRouter {
    private static func available(_ group: ModelGroup, in store: ProviderConfigStore) -> [String] {
        let logger = AppLogger(category: "ModelGroupRouter")
        return group.memberEntryIds.filter { reference in
            let reason: String
            if let entry = store.entry(for: reference) {
                if group.id.hasPrefix("senko-managed-") != (entry.providerInstanceId == SenkoManaged.instanceID) {
                    reason = "managed group/provider mismatch"
                } else if entry.isHidden { reason = "hidden" }
                else if let instance = store.instance(for: entry.providerInstanceId) {
                    if !instance.isEnabled { reason = "provider disabled" }
                    else if !instance.hasAnyCredential { reason = "no local credential" }
                    else { return true }
                } else { reason = "provider missing" }
            } else { reason = "model entry missing" }
            logger.debug("Group \(group.id) skipped member \(reference): \(reason)")
            return false
        }
    }

    static func resolve(group: ModelGroup, sessionId: String, store: ProviderConfigStore) -> String? {
        let members = available(group, in: store)
        guard !members.isEmpty else {
            AppLogger(category: "ModelGroupRouter").warning("Group \(group.id) has no available members (configured=\(group.memberEntryIds.count))")
            return nil
        }
        switch group.strategy {
        case .fallback: return members[0]
        case .loadBalance: return members[Int(sessionId.hashValue.magnitude % UInt(members.count))]
        }
    }

    static func nextFallback(group: ModelGroup, currentEntryId: String, store: ProviderConfigStore) -> String? {
        guard !group.id.hasPrefix("senko-managed-"),
              store.entry(for: currentEntryId)?.providerInstanceId != SenkoManaged.instanceID else { return nil }
        let members = available(group, in: store)
        guard let index = members.firstIndex(of: currentEntryId) else { return members.first }
        return members.count > 1 ? members[(index + 1) % members.count] : nil
    }

    static func unavailableMembers(group: ModelGroup, store: ProviderConfigStore) -> [(model: String, instance: String, reason: String)] {
        group.memberEntryIds.compactMap { reference in
            guard let entry = store.entry(for: reference), let instance = store.instance(for: entry.providerInstanceId) else { return nil }
            let reason: String
            if entry.isHidden { reason = AppLocalized("Hidden") }
            else if !instance.isEnabled { reason = AppLocalized("Disabled") }
            else if !instance.hasAnyCredential { reason = AppLocalized("Not logged in") }
            else { return nil }
            return (entry.model.displayName, instance.label, reason)
        }
    }
}
