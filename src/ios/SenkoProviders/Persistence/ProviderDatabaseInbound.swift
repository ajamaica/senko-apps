import Foundation

extension ProviderConfigDB {
    func upsertInstanceFromInbound(id: String, label: String, providerType: String, credentialType: String?,
        customBaseURL: String?, appendV1Suffix: Bool, imageEndpointMode: String?, imageEndpointResolved: String?,
        isEnabled: Bool, sortOrder: Int, secretBlob: String?, secretKind: String?, secretUpdatedAt: Double?,
        createdAt: Double, updatedAt: Double, extrasJson: String?, customUserAgent: String?, azureMode: Bool = false) -> Bool {
        if let previous = rows("SELECT updated_at FROM provider_instances WHERE id=?", [id])?.first?["updated_at"] as? Double, previous >= updatedAt { return false }
        insert("provider_instances", columns: ProviderDatabaseSchema.instanceColumns,
            values: [id, label, providerType, credentialType, customBaseURL, appendV1Suffix, imageEndpointMode,
                     imageEndpointResolved, customUserAgent, azureMode, isEnabled, sortValue(sortOrder), secretBlob,
                     secretKind, secretUpdatedAt, createdAt, updatedAt, extrasJson])
        return true
    }

    func upsertEntryFromInbound(id: String, providerInstanceId: String, baseModelJson: String, overridesJson: String?,
        isCustom: Bool, isHidden: Bool, userModifiedAt: Double?, sortOrder: Int, updatedAt: Double, extrasJson: String?) -> Bool {
        let old = rows("SELECT updated_at,user_modified_at,overrides_json,is_hidden FROM provider_model_entries WHERE id=?", [id])?.first
        if let stamp = old?["updated_at"] as? Double, stamp >= updatedAt { return false }
        let keepOverlay = (old?["user_modified_at"] as? Double).map { $0 > (userModifiedAt ?? 0) } ?? false
        insert("provider_model_entries", columns: ProviderDatabaseSchema.entryColumns,
            values: [id, providerInstanceId, baseModelJson, keepOverlay ? old?["overrides_json"] as? String : overridesJson,
                     isCustom, keepOverlay ? old?["is_hidden"] as? Bool ?? isHidden : isHidden,
                     keepOverlay ? old?["user_modified_at"] as? Double : userModifiedAt,
                     sortValue(sortOrder), updatedAt, extrasJson])
        return true
    }

    func upsertGroupFromInbound(id: String, name: String, strategy: String, fallbackStrategy: String,
        defaultThinkingLevel: String?, contextLimitTokens: Int?, contextLimitRemembered: Int?, memberEntryIdsJson: String,
        sortOrder: Int, updatedAt: Double, extrasJson: String?, inboundAddedMembers: [String: Date] = [:],
        inboundRemovedMembers: [String: Date] = [:]) -> Bool {
        // Read merge clocks independently of scalars, so partially migrated rows still merge membership.
        let local = rows("SELECT updated_at,member_entry_ids_json,removed_members_json,added_members_json FROM provider_model_groups WHERE id=?", [id])?.first
        let localTime = local?["updated_at"] as? Double
        let incomingWins = localTime.map { updatedAt > $0 } ?? true
        let oldOrder = decode([String].self, local?["member_entry_ids_json"] as? String) ?? []
        let incomingOrder = decode([String].self, memberEntryIdsJson) ?? []
        var added = Self.decodeMemberTimestamps(local?["added_members_json"] as? String)
        var removed = Self.decodeMemberTimestamps(local?["removed_members_json"] as? String)
        for key in oldOrder where added[key] == nil { added[key] = .distantPast }
        let oldAdded = added, oldRemoved = removed
        added.merge(inboundAddedMembers, uniquingKeysWith: max)
        removed.merge(inboundRemovedMembers, uniquingKeysWith: max)
        for key in oldOrder + incomingOrder where added[key] == nil { added[key] = .distantPast }
        let present = Set(added.keys.filter { added[$0]! >= (removed[$0] ?? .distantPast) })
        var visited = Set<String>()
        let priority = incomingWins ? incomingOrder + oldOrder : oldOrder + incomingOrder
        let order = (priority + present.sorted()).filter { present.contains($0) && visited.insert($0).inserted }
        added = added.filter { present.contains($0.key) }
        removed = removed.filter { !present.contains($0.key) }
        let membersJSON = encode(order) ?? "[]"
        let addedJSON = Self.encodeMemberTimestamps(added)
        let removedJSON = Self.encodeMemberTimestamps(removed)
        if !incomingWins, order == oldOrder, added == oldAdded, removed == oldRemoved { return false }
        let scalars = incomingWins ? nil : rows("SELECT \(ProviderDatabaseSchema.groupCoreColumns) FROM provider_model_groups WHERE id=?", [id])?.first
        insert("provider_model_groups", columns: ProviderDatabaseSchema.groupColumns,
            values: [id, scalars?["name"] as? String ?? name, scalars?["strategy"] as? String ?? strategy,
                     scalars?["fallback_strategy"] as? String ?? fallbackStrategy,
                     scalars != nil ? scalars?["default_thinking_level"] as? String : defaultThinkingLevel,
                     scalars != nil ? scalars?["context_limit_tokens"] as? Int : contextLimitTokens,
                     scalars != nil ? scalars?["context_limit_remembered"] as? Int : contextLimitRemembered,
                     membersJSON, scalars?["sort_order"] as? Int ?? sortValue(sortOrder),
                     scalars?["updated_at"] as? Double ?? updatedAt,
                     scalars != nil ? scalars?["extras_json"] as? String : extrasJson, removedJSON, addedJSON])
        return true
    }
    func encode<T: Encodable>(_ value: T) -> String? {
        (try? JSONEncoder().encode(value)).flatMap { String(data: $0, encoding: .utf8) }
    }
    func decode<T: Decodable>(_ type: T.Type, _ text: String?) -> T? {
        guard let text else { return nil }
        return try? JSONDecoder().decode(type, from: Data(text.utf8))
    }
}
