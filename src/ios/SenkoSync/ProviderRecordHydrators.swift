import Foundation

// Hydrators for the per-record provider types (icloud-sync spec §6.9) and the
// provider v3 kill switch (§6.12). They read and write the provider SQLite
// database directly through `ProviderConfigStore.shared.db`; the database
// enforces LWW on `updated_at` and the group member union (providers spec
// §2.2.4). After any change the store is refreshed from a database dump,
// coalesced so a burst of records costs one refresh.

/// Whether provider v3 is the authoritative inbound surface. On (the
/// default), the per-record types apply and the legacy whole-file record is
/// ignored. Key `cloudSync.providerV3.enabled`, shared with every build.
enum ProviderV3Bootstrap {
    static let enabledKey = "cloudSync.providerV3.enabled"

    static var isEnabled: Bool {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: enabledKey) != nil else { return true }
        return defaults.bool(forKey: enabledKey)
    }

    static func setEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: enabledKey)
    }
}

/// One store refresh 250 ms after the last request: dump the database off
/// the main actor, then apply it through the store's inbound path (which
/// never marks anything dirty).
@MainActor
final class ProviderSyncRefresher {
    static let shared = ProviderSyncRefresher()
    static let delay: TimeInterval = 0.25

    private let apply: @MainActor (ProviderConfig) -> Void
    private var pending: Task<Void, Never>?
    /// Refreshes applied so far (tests).
    private(set) var appliedCount = 0
    /// Requests received so far (tests).
    private(set) var requestCount = 0

    init(apply: @escaping @MainActor (ProviderConfig) -> Void = { ProviderConfigStore.shared.applyMergedConfigFromSync($0) }) {
        self.apply = apply
    }

    func request() {
        requestCount += 1
        pending?.cancel()
        pending = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: SyncCore.nanoseconds(Self.delay))
            guard !Task.isCancelled, let db = ProviderConfigStore.shared.db else { return }
            let dump = await db.dumpProviderConfig()
            // A newer request arrived during the dump; it will dump again.
            guard !Task.isCancelled, let self else { return }
            self.apply(dump)
            self.appliedCount += 1
        }
    }

    /// Waits for the pending refresh, if any (tests).
    func settle() async { await pending?.value }
}

@MainActor
enum ProviderRecordHydrators {
    static func register(into hydrators: SyncCoreHydrators, store: ChatStore,
                         refresher: ProviderSyncRefresher? = nil) {
        let refresher = refresher ?? .shared
        registerInstances(hydrators, store, refresher)
        registerEntries(hydrators, store, refresher)
        registerGroups(hydrators, store, refresher)
        registerThinkingRules(hydrators, store)
    }

    private static var database: ProviderConfigDB? { ProviderConfigStore.shared.db }

    private static func isTombstoned(_ type: String, _ ids: [String], clock: Date, store: ChatStore) async -> Bool {
        for id in ids {
            if await store.isRecentlyDeletedRecord(type: type, id: id, remoteUpdatedAt: clock) {
                hydratorLog.info("[iCloud] \(type) \(id.prefix(24)) refused: deleted here")
                return true
            }
        }
        return false
    }

    // MARK: - Row readers

    /// Typed access to a raw database row (`[column: value]`, optionals boxed).
    struct Row {
        let values: [String: Any]
        func text(_ key: String) -> String? { values[key] as? String }
        func bool(_ key: String, default value: Bool) -> Bool { (values[key] as? Bool) ?? value }
        func int(_ key: String) -> Int? { values[key] as? Int }
        func seconds(_ key: String) -> Double? { values[key] as? Double }
        func date(_ key: String) -> Date { Date(unixSeconds: seconds(key)) }
        func optionalDate(_ key: String) -> Date? { seconds(key).map { Date(unixSeconds: $0) } }
    }

    // MARK: - ProviderInstanceV3

    private static func registerInstances(_ hydrators: SyncCoreHydrators, _ store: ChatStore,
                                          _ refresher: ProviderSyncRefresher) {
        let type = SyncedRecordTypes.providerInstance.recordType
        hydrators.register(
            recordType: type,
            builder: { id in
                await database?.syncRecord(.instance, id: id)
            },
            merger: { record in
                guard let db = database else { return }
                let id = record.id.id
                let clock = record.lwwClock
                guard !id.isEmpty, !(await isTombstoned(type, [id], clock: clock, store: store)) else { return }
                let now = Date()
                let applied = await db.upsertInstanceFromInbound(
                    id: id, label: record.string("label") ?? "", providerType: record.string("providerType") ?? "",
                    credentialType: record.string("credentialType"), customBaseURL: record.string("customBaseURL"),
                    appendV1Suffix: record.bool("appendV1Suffix") ?? true,
                    imageEndpointMode: record.string("imageEndpointMode"),
                    imageEndpointResolved: record.string("imageEndpointResolved"),
                    isEnabled: record.bool("isEnabled") ?? true, sortOrder: record.int("sortOrder") ?? 0,
                    secretBlob: record.string("secretBlob"), secretKind: record.string("secretKind"),
                    secretUpdatedAt: record.date("secretUpdatedAt")?.timeIntervalSince1970,
                    createdAt: (record.date("createdAt") ?? now).timeIntervalSince1970,
                    updatedAt: clock.timeIntervalSince1970, extrasJson: record.string("extrasJson"),
                    customUserAgent: record.string("customUserAgent"), azureMode: record.bool("azureMode") ?? false)
                if applied { refresher.request() }
            },
            deletionApplier: { id in
                guard let db = database else { return }
                // The row's entries go with it (foreign-key cascade).
                await db.deleteInstanceRow(id: id)
                refresher.request()
            })
    }

    nonisolated static func buildInstance(id: String, row: Row) -> PortableRecord {
        let record = SyncedProviderInstanceV3(
            id: id, label: row.text("label") ?? "", providerType: row.text("provider_type") ?? "",
            credentialType: row.text("credential_type"), customBaseURL: row.text("custom_base_url"),
            appendV1Suffix: row.bool("append_v1_suffix", default: true) ? 1 : 0,
            imageEndpointMode: row.text("image_endpoint_mode"), imageEndpointResolved: row.text("image_endpoint_resolved"),
            isEnabled: row.bool("is_enabled", default: true) ? 1 : 0, sortOrder: row.int("sort_order") ?? 0,
            secretBlob: row.text("secret_blob"), secretKind: row.text("secret_kind"),
            secretUpdatedAt: row.optionalDate("secret_updated_at"), createdAt: row.date("created_at"),
            updatedAt: row.date("updated_at"), extrasJson: row.text("extras_json"),
            customUserAgent: row.text("custom_user_agent"), azureMode: row.bool("azure_mode", default: false) ? 1 : 0)
        return SyncedRecordTypes.providerInstance.buildPortable(record)
    }

    // MARK: - ProviderModelEntryV3

    /// The local row id for an inbound entry: a slash id is already the
    /// composite key; otherwise `<providerInstanceId>/<modelId>` from the
    /// record when both are known; else the record id as is.
    nonisolated static func canonicalEntryId(recordId: String, providerInstanceId: String?, baseModelJson: String?) -> String {
        if recordId.contains("/") { return recordId }
        guard let instance = providerInstanceId, !instance.isEmpty,
              let json = baseModelJson,
              let object = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any],
              let model = object["id"] as? String, !model.isEmpty else { return recordId }
        return "\(instance)/\(model)"
    }

    /// Alias pairs (legacy uuid → composite key) an inbound entry teaches.
    nonisolated static func aliasPairs(recordId: String, legacyUuid: String?, canonical: String) -> [String: String] {
        guard canonical.contains("/") else { return [:] }
        var pairs: [String: String] = [:]
        for alias in [legacyUuid, recordId].compactMap({ $0 }) where !alias.isEmpty && !alias.contains("/") && alias != canonical {
            pairs[alias] = canonical
        }
        return pairs
    }

    private static func registerEntries(_ hydrators: SyncCoreHydrators, _ store: ChatStore,
                                        _ refresher: ProviderSyncRefresher) {
        let type = SyncedRecordTypes.providerModelEntry.recordType
        hydrators.register(
            recordType: type,
            builder: { id in
                await database?.syncRecord(.entry, id: id)
            },
            merger: { record in
                guard let db = database else { return }
                let rawId = record.id.id
                guard !rawId.isEmpty else { return }
                let instanceId = record.string("providerInstanceId") ?? ""
                let baseModelJson = record.string("baseModelJson") ?? ""
                let canonical = canonicalEntryId(recordId: rawId, providerInstanceId: instanceId, baseModelJson: baseModelJson)
                let clock = record.lwwClock
                let guarded = canonical == rawId ? [rawId] : [canonical, rawId]
                guard !(await isTombstoned(type, guarded, clock: clock, store: store)) else { return }
                let applied = await db.upsertEntryFromInbound(
                    id: canonical, providerInstanceId: instanceId, baseModelJson: baseModelJson,
                    overridesJson: record.string("overridesJson"), isCustom: record.bool("isCustom") ?? false,
                    isHidden: record.bool("isHidden") ?? false,
                    userModifiedAt: record.date("userModifiedAt")?.timeIntervalSince1970,
                    sortOrder: record.int("sortOrder") ?? 0, updatedAt: clock.timeIntervalSince1970,
                    extrasJson: record.string("extrasJson"))
                let pairs = aliasPairs(recordId: rawId, legacyUuid: record.string("legacyUuid"), canonical: canonical)
                if !pairs.isEmpty { ProviderConfigStore.shared.learnLegacyUuids(pairs) }
                if applied { refresher.request() }
            },
            deletionApplier: { id in
                guard let db = database else { return }
                await db.deleteEntryRow(id: id)
                if let canonical = ProviderConfigStore.shared.canonicalEntryId(forLegacy: id), canonical != id {
                    await db.deleteEntryRow(id: canonical)
                }
                refresher.request()
            })
    }

    /// `legacyUuid` stays nil: the row has no uuid column (providers spec
    /// R12), and receivers learn the alias from a slash-less record id.
    nonisolated static func buildEntry(id: String, row: Row) -> PortableRecord {
        let record = SyncedProviderModelEntryV3(
            id: id, providerInstanceId: row.text("provider_instance_id") ?? "",
            baseModelJson: row.text("base_model_json") ?? "{}", overridesJson: row.text("overrides_json"),
            isCustom: row.bool("is_custom", default: false) ? 1 : 0, isHidden: row.bool("is_hidden", default: false) ? 1 : 0,
            userModifiedAt: row.optionalDate("user_modified_at"), sortOrder: row.int("sort_order") ?? 0,
            updatedAt: row.date("updated_at"), extrasJson: row.text("extras_json"), legacyUuid: nil)
        return SyncedRecordTypes.providerModelEntry.buildPortable(record)
    }

    // MARK: - ProviderModelGroupV3

    /// `removedMembersJson` on the wire: `{}` when both maps are empty, else
    /// exactly `{"added":<map>,"removed":<map>}` (entry id → Unix seconds).
    nonisolated static func memberEnvelope(added: [String: Date], removed: [String: Date]) -> String {
        guard !(added.isEmpty && removed.isEmpty) else { return "{}" }
        return "{\"added\":\(ProviderConfigDB.encodeMemberTimestamps(added)),\"removed\":\(ProviderConfigDB.encodeMemberTimestamps(removed))}"
    }

    /// Reads the envelope back. Absent, empty, `{}` or malformed text gives
    /// two empty maps; an object without `added`/`removed` keys whose values
    /// are all numbers is read as a bare removed map. Non-numeric or
    /// non-finite times are skipped.
    nonisolated static func decodeMemberEnvelope(_ json: String?) -> (added: [String: Date], removed: [String: Date]) {
        guard let json, let object = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] else {
            return ([:], [:])
        }
        func map(_ value: Any?) -> [String: Date] {
            guard let raw = value as? [String: Any] else { return [:] }
            var out: [String: Date] = [:]
            for (id, time) in raw {
                guard let number = time as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                      number.doubleValue.isFinite else { continue }
                out[id] = Date(timeIntervalSince1970: number.doubleValue)
            }
            return out
        }
        if object["added"] != nil || object["removed"] != nil {
            return (map(object["added"]), map(object["removed"]))
        }
        let bare = object.values.allSatisfy { $0 is NSNumber }
        return ([:], bare ? map(object) : [:])
    }

    private static func registerGroups(_ hydrators: SyncCoreHydrators, _ store: ChatStore,
                                       _ refresher: ProviderSyncRefresher) {
        let type = SyncedRecordTypes.providerModelGroup.recordType
        hydrators.register(
            recordType: type,
            builder: { id in
                await database?.syncRecord(.group, id: id)
            },
            merger: { record in
                guard let db = database else { return }
                let id = record.id.id
                let clock = record.lwwClock
                guard !id.isEmpty, !(await isTombstoned(type, [id], clock: clock, store: store)) else { return }
                let members = decodeMemberEnvelope(record.string("removedMembersJson"))
                let memberJson = record.string("memberEntryIdsJson") ?? "[]"
                let applied = await db.upsertGroupFromInbound(
                    id: id, name: record.string("name") ?? "", strategy: record.string("strategy") ?? "fallback",
                    fallbackStrategy: record.string("fallbackStrategy") ?? "limited",
                    defaultThinkingLevel: record.string("defaultThinkingLevel"),
                    contextLimitTokens: record.int("contextLimitTokens"),
                    contextLimitRemembered: record.int("contextLimitRemembered"), memberEntryIdsJson: memberJson,
                    sortOrder: record.int("sortOrder") ?? 0, updatedAt: clock.timeIntervalSince1970,
                    extrasJson: record.string("extrasJson"), inboundAddedMembers: members.added,
                    inboundRemovedMembers: members.removed)
                if applied {
                    logOrphans(groupId: id, memberJson: memberJson)
                    refresher.request()
                }
            },
            deletionApplier: { id in
                guard let db = database else { return }
                await db.deleteGroupRow(id: id)
                refresher.request()
            })
    }

    nonisolated static func buildGroup(id: String, row: Row) -> PortableRecord {
        let envelope = memberEnvelope(added: ProviderConfigDB.decodeMemberTimestamps(row.text("added_members_json")),
                                      removed: ProviderConfigDB.decodeMemberTimestamps(row.text("removed_members_json")))
        let record = SyncedProviderModelGroupV3(
            id: id, name: row.text("name") ?? "", strategy: row.text("strategy") ?? "fallback",
            fallbackStrategy: row.text("fallback_strategy") ?? "limited",
            defaultThinkingLevel: row.text("default_thinking_level"), contextLimitTokens: row.int("context_limit_tokens"),
            contextLimitRemembered: row.int("context_limit_remembered"),
            memberEntryIdsJson: row.text("member_entry_ids_json") ?? "[]", sortOrder: row.int("sort_order") ?? 0,
            updatedAt: row.date("updated_at"), extrasJson: row.text("extras_json"), removedMembersJson: envelope)
        return SyncedRecordTypes.providerModelGroup.buildPortable(record)
    }

    /// Members that resolve to no local entry are only logged (providers
    /// spec R4): they may belong to an instance that hasn't arrived yet.
    private static func logOrphans(groupId: String, memberJson: String) {
        guard let members = try? JSONDecoder().decode([String].self, from: Data(memberJson.utf8)), !members.isEmpty else { return }
        let entries = ProviderConfigStore.shared.modelEntries
        let known = Set(entries.map(\.id)).union(entries.map(\.uuid))
        let orphans = members.filter { !known.contains($0) }
        if !orphans.isEmpty {
            hydratorLog.info("[iCloud] ProviderModelGroupV3 \(groupId.prefix(8)): \(orphans.count) member(s) not found locally")
        }
    }

    // MARK: - ProviderThinkingRuleV3

    private static func registerThinkingRules(_ hydrators: SyncCoreHydrators, _ store: ChatStore) {
        let type = SyncedRecordTypes.providerThinkingRule.recordType
        hydrators.register(
            recordType: type,
            builder: { id in
                await database?.syncRecord(.thinkingRule, id: id)
            },
            merger: { record in
                guard let db = database else { return }
                let id = record.id.id
                guard !id.isEmpty, let instanceId = record.required("instanceId"),
                      ProviderConfigStore.shared.config.instances.contains(where: { $0.id == instanceId }) else { return }
                let clock = record.lwwClock
                guard !(await isTombstoned(type, [id], clock: clock, store: store)) else { return }
                let applied = await db.upsertThinkingRuleFromInbound(
                    id: id, instanceId: instanceId, sortOrder: record.int("sortOrder") ?? 0,
                    scopeKind: record.string("scopeKind") ?? "allModels", scopePattern: record.string("scopePattern"),
                    wireFormatJson: record.string("wireFormatJson") ?? "{}", echoField: record.string("echoField"),
                    echoTiming: record.string("echoTiming"), label: record.string("label") ?? "",
                    createdAt: (record.date("createdAt") ?? Date()).timeIntervalSince1970,
                    updatedAt: clock.timeIntervalSince1970)
                if applied { await ProviderConfigStore.shared.reloadThinkingRuleCache() }
            },
            deletionApplier: { id in
                guard let db = database else { return }
                await db.deleteThinkingRule(id: id)
                await ProviderConfigStore.shared.reloadThinkingRuleCache()
            })
    }

    nonisolated static func buildThinkingRule(id: String, row: Row) -> PortableRecord {
        let record = SyncedProviderThinkingRuleV3(
            id: id, instanceId: row.text("instance_id") ?? "", sortOrder: row.int("sort_order") ?? 0,
            scopeKind: row.text("scope_kind") ?? "allModels", scopePattern: row.text("scope_pattern"),
            wireFormatJson: row.text("wire_format_json") ?? "{}", echoField: row.text("echo_field"),
            echoTiming: row.text("echo_timing"), label: row.text("label") ?? "", createdAt: row.date("created_at"),
            updatedAt: row.date("updated_at"))
        return SyncedRecordTypes.providerThinkingRule.buildPortable(record)
    }
}

extension ProviderConfigDB {
    enum SyncRowKind: Sendable { case instance, entry, group, thinkingRule }

    /// The outbound record for one row, built on the database actor so the
    /// raw row never leaves it. Nil when the row is gone.
    func syncRecord(_ kind: SyncRowKind, id: String) -> PortableRecord? {
        typealias H = ProviderRecordHydrators
        switch kind {
        case .instance: return instanceRow(id: id).map { H.buildInstance(id: id, row: H.Row(values: $0)) }
        case .entry: return entryRow(id: id).map { H.buildEntry(id: id, row: H.Row(values: $0)) }
        case .group: return groupRow(id: id).map { H.buildGroup(id: id, row: H.Row(values: $0)) }
        case .thinkingRule: return thinkingRuleRow(id: id).map { H.buildThinkingRule(id: id, row: H.Row(values: $0)) }
        }
    }
}
