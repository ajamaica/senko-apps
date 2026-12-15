import Foundation
import CryptoKit

extension Notification.Name {
    static let cloudSyncDidFetchChanges = Notification.Name("cloudSyncDidFetchChanges")
}

/// Compatibility boundary for legacy whole-file sync and backup restoration.
/// Behavior is pinned by the independent provider-sync characterization suite.
@available(iOS 17.0, *)
@MainActor
enum ProviderConfigSyncMerge {
    static var lastUploadedProviderConfigHash: String?
    static var lastUploadedEnvVarHash: String?

    enum ProviderConfigMergeOutcome {
        case applied, skippedDecodeFailure, skippedOwnEcho, skippedLocalDirty
    }

    private static var nextConfigRepublish = Date.distantPast
    private static var nextEnvironmentRepublish = Date.distantPast

    static func exportProviderSecrets(configJson: String) -> String {
        guard let config = decode(ProviderConfig.self, configJson) else { return "[]" }
        let records: [[String: Any]] = config.instances.compactMap { provider in
            guard let key = ProviderKeychainHelper.loadAPIKey(instanceId: provider.id), !key.isEmpty else { return nil }
            return ["instanceId": provider.id,
                    "apiKey": Data(key.utf8).base64EncodedString(),
                    "updatedAt": ProviderKeychainHelper.apiKeySavedAt(instanceId: provider.id).timeIntervalSince1970]
        }
        guard let bytes = try? JSONSerialization.data(withJSONObject: records) else { return "[]" }
        return String(decoding: bytes, as: UTF8.self)
    }

    static func importProviderSecrets(secretsJson: String) {
        for record in secretRecords(secretsJson) {
            guard let id = record["instanceId"] as? String,
                  let value = secret(record["apiKey"]), !value.isEmpty else { continue }
            let stamp: Double?
            if let number = record["updatedAt"] as? NSNumber {
                stamp = number.doubleValue
            } else if let text = record["updatedAt"] as? String {
                stamp = Double(text)
            } else {
                stamp = nil
            }
            if ProviderKeychainHelper.loadAPIKey(instanceId: id) != nil {
                guard let stamp,
                      Date(timeIntervalSince1970: stamp) > ProviderKeychainHelper.apiKeySavedAt(instanceId: id) else { continue }
            }
            ProviderKeychainHelper.saveAPIKey(value, instanceId: id)
            if let stamp {
                ProviderKeychainHelper.stampAPIKeySavedAt(Date(timeIntervalSince1970: stamp), instanceId: id)
            }
        }
    }

    static func importEnvVarSecrets(secretsJson: String) {
        for record in secretRecords(secretsJson) {
            guard let key = record["key"] as? String,
                  EnvVarStore.loadValueSync(forKey: key) == nil,
                  let value = secret(record["value"]), !value.isEmpty else { continue }
            EnvVarStore.saveValueSync(value, forKey: key)
        }
    }

    @discardableResult
    static func mergeProviderConfigForRestore(_ remote: ProviderConfig) async -> ProviderConfigMergeOutcome {
        let result = reconcile(local: ProviderConfigStore.shared.config, incoming: remote, restoring: true)
        ProviderConfigStore.shared.applyMergedConfigFromSync(result.config)
        await ChatStore.shared.markDirty(recordType: "ProviderConfig", recordId: "provider-config")
        return .applied
    }

    @discardableResult
    static func mergeProviderConfig(remoteJson: String) async -> ProviderConfigMergeOutcome {
        guard let remote = decode(ProviderConfig.self, remoteJson) else { return .skippedDecodeFailure }
        guard digest(remoteJson) != lastUploadedProviderConfigHash else { return .skippedOwnEcho }
        let pending = await ChatStore.shared.loadDirtyRecords()
        guard !pending.contains(where: { $0.recordType == "ProviderConfigV2" && $0.recordId == "provider-config" }) else {
            return .skippedLocalDirty
        }
        // Read the store after the ledger suspension so edits made while awaiting
        // the actor participate in this merge.
        let result = reconcile(local: ProviderConfigStore.shared.config, incoming: remote, restoring: false)
        ProviderConfigStore.shared.applyMergedConfigFromSync(result.config)
        let now = Date()
        if result.needsRepublish && now >= nextConfigRepublish {
            nextConfigRepublish = now.addingTimeInterval(60)
            await ChatStore.shared.markDirty(recordType: "ProviderConfig", recordId: "provider-config")
        }
        return .applied
    }

    static func mergeEnvVars(remoteJson: String) {
        guard digest(remoteJson) != lastUploadedEnvVarHash,
              let remote = decode([EnvVarEntry].self, remoteJson),
              let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first else { return }
        let location = library.appendingPathComponent("SenkoChat/env-vars.json")
        let local = (try? Data(contentsOf: location)).flatMap { try? JSONDecoder().decode([EnvVarEntry].self, from: $0) } ?? []
        var records = indexed(local, by: \.id)
        for record in remote { records[record.id] = record }
        let output = records.values.sorted { $0.createdAt < $1.createdAt }
        if let bytes = try? JSONEncoder().encode(output) { try? bytes.write(to: location, options: .atomic) }
        EnvVarStore.shared.reloadFromDisk()
        let now = Date()
        if Set(local.map(\.id)) != Set(remote.map(\.id)), now >= nextEnvironmentRepublish {
            nextEnvironmentRepublish = now.addingTimeInterval(60)
            Task { await ChatStore.shared.markDirty(recordType: "EnvVar", recordId: "env-vars") }
        }
    }

    private struct Reconciliation {
        var config: ProviderConfig
        var needsRepublish: Bool
    }

    private static func reconcile(local: ProviderConfig, incoming: ProviderConfig, restoring: Bool) -> Reconciliation {
        // Starting with the local value makes all device-specific selections
        // survive, including empty selections and session inference settings.
        var output = local
        output.deletedInstances = deletionUnion(local.deletedInstances, incoming.deletedInstances)
        output.deletedModelEntries = deletionUnion(local.deletedModelEntries, incoming.deletedModelEntries)
        output.deletedModelGroups = deletionUnion(local.deletedModelGroups, incoming.deletedModelGroups)
        let removedProviders = Set(output.deletedInstances.map(\.id))
        let removedEntries = Set(output.deletedModelEntries.map(\.id))
        let removedGroups = Set(output.deletedModelGroups.map(\.id))

        var providers = indexed(local.instances, by: \.id)
        for provider in incoming.instances { providers[provider.id] = provider }
        for id in removedProviders { providers.removeValue(forKey: id) }
        if restoring {
            output.instances = restoreOrder(incoming.instances.map(\.id), local.instances.map(\.id)).compactMap { providers[$0] }
        } else {
            output.instances = providers.values.sorted { $0.id < $1.id }
        }

        output.modelEntries = local.modelEntries.filter {
            !removedProviders.contains($0.providerInstanceId) && !removedEntries.contains($0.compositeKey)
        }
        for remote in incoming.modelEntries where remote.isUserModified {
            guard !removedProviders.contains(remote.providerInstanceId), !removedEntries.contains(remote.compositeKey) else { continue }
            if let index = output.modelEntries.firstIndex(where: { $0.compositeKey == remote.compositeKey }) {
                let existing = output.modelEntries[index]
                let differs = existing.overrides != remote.overrides || existing.isHidden != remote.isHidden
                if differs && (remote.userModifiedAt ?? .distantPast) > (existing.userModifiedAt ?? .distantPast) {
                    output.modelEntries[index].overrides = remote.overrides
                    output.modelEntries[index].isHidden = remote.isHidden
                    output.modelEntries[index].userModifiedAt = remote.userModifiedAt
                }
            } else if remote.isCustom {
                output.modelEntries.append(remote)
            }
        }

        var groups = indexed(local.modelGroups, by: \.id)
        var groupOrder = local.modelGroups.map(\.id)
        for var remote in incoming.modelGroups {
            if let existing = groups[remote.id] {
                var seen = Set(remote.memberEntryIds)
                remote.memberEntryIds += existing.memberEntryIds.filter { seen.insert($0).inserted }
            } else {
                groupOrder.append(remote.id)
            }
            groups[remote.id] = remote
        }
        if restoring { groupOrder = restoreOrder(incoming.modelGroups.map(\.id), local.modelGroups.map(\.id)) }
        output.modelGroups = groupOrder.filter { !removedGroups.contains($0) }.compactMap { groups[$0] }

        let needsRepublish = hasExtra(local.instances.map(\.id), incoming.instances.map(\.id))
            || hasExtra(local.modelEntries.filter { $0.isUserModified && !removedEntries.contains($0.compositeKey) }.map(\.compositeKey), incoming.modelEntries.filter(\.isUserModified).map(\.compositeKey))
            || hasExtra(local.modelGroups.map(\.id), incoming.modelGroups.map(\.id))
            || hasExtra(output.deletedInstances.map(\.id), incoming.deletedInstances.map(\.id))
            || hasExtra(output.deletedModelEntries.map(\.id), incoming.deletedModelEntries.map(\.id))
            || hasExtra(output.deletedModelGroups.map(\.id), incoming.deletedModelGroups.map(\.id))
        return Reconciliation(config: output, needsRepublish: needsRepublish)
    }

    private static func deletionUnion(_ left: [ProviderConfigTombstone], _ right: [ProviderConfigTombstone]) -> [ProviderConfigTombstone] {
        var dates: [String: Date] = [:]
        for record in left + right {
            dates[record.id] = max(dates[record.id] ?? .distantPast, record.deletedAt)
        }
        return dates.keys.sorted().map { ProviderConfigTombstone(id: $0, deletedAt: dates[$0]!) }
    }

    private static func indexed<Value>(_ values: [Value], by key: KeyPath<Value, String>) -> [String: Value] {
        values.reduce(into: [:]) { $0[$1[keyPath: key]] = $1 }
    }

    private static func restoreOrder(_ remote: [String], _ local: [String]) -> [String] {
        let remoteIDs = Set(remote)
        return remote + local.filter { !remoteIDs.contains($0) }
    }

    private static func hasExtra(_ result: [String], _ remote: [String]) -> Bool {
        !Set(result).isSubset(of: Set(remote))
    }

    private static func decode<Value: Decodable>(_ type: Value.Type, _ text: String) -> Value? {
        try? JSONDecoder().decode(type, from: Data(text.utf8))
    }

    private static func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func secretRecords(_ text: String) -> [[String: Any]] {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [[String: Any]] ?? []
    }

    private static func secret(_ value: Any?) -> String? {
        guard let text = value as? String, let bytes = Data(base64Encoded: text) else { return nil }
        return String(data: bytes, encoding: .utf8)
    }
}
