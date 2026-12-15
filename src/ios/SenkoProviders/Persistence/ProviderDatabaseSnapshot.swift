import Foundation

extension ProviderConfigDB {
    func bulkReplace(from config: ProviderConfig, preserveLocalOnlyStateIfEmpty: Bool = false) {
        guard database.execute("BEGIN IMMEDIATE") else { return }
        database.beginStatementBatch()
        defer { database.endStatementBatch() }
        let preservePins = preserveLocalOnlyStateIfEmpty && config.agentLoopModelEntryIds.isEmpty && config.agentLoopGroupIds.isEmpty && count("provider_agent_loop_ids") > 0
        for table in ["provider_model_groups", "provider_model_entries", "provider_instances", "provider_session_bindings", "provider_session_inference_configs"] {
            database.execute("DELETE FROM " + table)
        }
        database.execute("DELETE FROM provider_local_kv WHERE key IS NOT 'legacyUuidMap'")
        if !preservePins { database.execute("DELETE FROM provider_agent_loop_ids") }
        let now = Date().timeIntervalSince1970
        for (position, instance) in config.instances.enumerated() {
            insert("provider_instances", columns: ProviderDatabaseSchema.instanceColumns,
                values: [instance.id, instance.label, instance.unknownProviderTypeRaw ?? instance.providerType.rawValue,
                         instance.credentialType.rawValue, instance.customBaseURL, instance.appendV1Suffix,
                         instance.imageEndpointMode.rawValue, instance.imageEndpointResolved?.rawValue,
                         instance.customUserAgent, instance.azureMode, instance.isEnabled, sortValue(position),
                         nil, nil, nil, instance.createdAt.timeIntervalSince1970, now, nil])
        }
        for (position, entry) in config.modelEntries.enumerated() {
            insert("provider_model_entries", columns: ProviderDatabaseSchema.entryColumns,
                values: [entry.uuid, entry.providerInstanceId, encode(entry.baseModel) ?? "{}",
                         entry.overrides == ModelOverrides() ? nil : encode(entry.overrides), entry.isCustom, entry.isHidden,
                         entry.userModifiedAt?.timeIntervalSince1970, sortValue(position), entry.userModifiedAt?.timeIntervalSince1970 ?? now, nil])
        }
        for (position, group) in config.modelGroups.enumerated() {
            insert("provider_model_groups", columns: ProviderDatabaseSchema.groupColumns,
                values: [group.id, group.name, group.strategy.rawValue, group.fallbackStrategy.rawValue,
                         group.defaultThinkingLevel?.rawValue, group.contextLimitTokens, group.lastContextLimitTokens,
                         encode(group.memberEntryIds) ?? "[]", sortValue(position), now, nil,
                         Self.encodeMemberTimestamps(group.removedMembers), Self.encodeMemberTimestamps(group.addedMembers)])
        }
        let selectors: [(String, String?)] = [("defaultPrimaryGroupId", config.defaultPrimaryGroupId), ("defaultSubGroupId", config.defaultSubGroupId),
            ("voiceInputGroupId", config.voiceInputGroupId), ("voiceOutputGroupId", config.voiceOutputGroupId), ("visionGroupId", config.visionGroupId)]
        for (key, value) in selectors { if let value { insert("provider_local_kv", columns: "key,value", values: [key, value]) } }
        for (id, binding) in config.sessionBindings {
            if let json = encode(binding) { insert("provider_session_bindings", columns: "session_id,binding_json,updated_at", values: [id, json, now]) }
        }
        for (id, inference) in config.sessionInferenceConfigs {
            if let json = encode(inference) { insert("provider_session_inference_configs", columns: "session_id,config_json,updated_at", values: [id, json, now]) }
        }
        if !preservePins {
            for (kind, ids) in [("entry", config.agentLoopModelEntryIds), ("group", config.agentLoopGroupIds)] {
                for (position, id) in ids.enumerated() { insert("provider_agent_loop_ids", columns: "kind,target_id,sort_order", values: [kind, id, sortValue(position)]) }
            }
        }
        database.execute("COMMIT")
    }

    func dumpProviderConfig() -> ProviderConfig {
        var config = ProviderConfig.empty
        config.instances = loadAllInstanceRows().map { row in
            let raw = row["provider_type"] as? String ?? ""
            return ProviderInstance(id: row["id"] as? String ?? "", label: row["label"] as? String ?? "",
                providerType: ProviderType(rawValue: raw) ?? .unsupported,
                credentialType: ProviderCredential(rawValue: row["credential_type"] as? String ?? "") ?? .apiKey,
                isEnabled: row["is_enabled"] as? Bool ?? true, createdAt: Date(timeIntervalSince1970: row["created_at"] as? Double ?? 0),
                customBaseURL: row["custom_base_url"] as? String, appendV1Suffix: row["append_v1_suffix"] as? Bool ?? true,
                imageEndpointMode: ImageEndpointMode(rawValue: row["image_endpoint_mode"] as? String ?? "") ?? .auto,
                imageEndpointResolved: (row["image_endpoint_resolved"] as? String).flatMap(ImageEndpointMode.init(rawValue:)),
                customUserAgent: row["custom_user_agent"] as? String, azureMode: row["azure_mode"] as? Bool ?? false,
                unknownProviderTypeRaw: ProviderType(rawValue: raw) == nil ? raw : nil)
        }
        config.modelEntries = loadAllEntryRows().compactMap { row in
            guard let model = decode(LLMModel.self, row["base_model_json"] as? String) else {
                AppLogger(category: "ProviderConfigDB").warning("Skipped unreadable model id=\(row["id"] as? String ?? "unknown")")
                return nil
            }
            return ModelEntry(uuid: row["id"] as? String ?? "", providerInstanceId: row["provider_instance_id"] as? String ?? "", model: model,
                overrides: decode(ModelOverrides.self, row["overrides_json"] as? String) ?? ModelOverrides(),
                isCustom: row["is_custom"] as? Bool ?? false, isHidden: row["is_hidden"] as? Bool ?? false,
                userModifiedAt: (row["user_modified_at"] as? Double).map(Date.init(timeIntervalSince1970:)))
        }
        config.modelGroups = loadAllGroupRows().compactMap { row in
            guard let strategy = RoutingStrategy(rawValue: row["strategy"] as? String ?? ""),
                  let fallback = FallbackStrategy(rawValue: row["fallback_strategy"] as? String ?? ""),
                  let members = decode([String].self, row["member_entry_ids_json"] as? String) else { return nil }
            return ModelGroup(id: row["id"] as? String ?? "", name: row["name"] as? String ?? "", memberEntryIds: members,
                strategy: strategy, fallbackStrategy: fallback, defaultThinkingLevel: (row["default_thinking_level"] as? String).map(ThinkingLevel.decoded),
                contextLimitTokens: row["context_limit_tokens"] as? Int, lastContextLimitTokens: row["context_limit_remembered"] as? Int,
                addedMembers: Self.decodeMemberTimestamps(row["added_members_json"] as? String), removedMembers: Self.decodeMemberTimestamps(row["removed_members_json"] as? String))
        }
        config.defaultPrimaryGroupId = localKV("defaultPrimaryGroupId"); config.defaultSubGroupId = localKV("defaultSubGroupId")
        config.voiceInputGroupId = localKV("voiceInputGroupId"); config.voiceOutputGroupId = localKV("voiceOutputGroupId"); config.visionGroupId = localKV("visionGroupId")
        for row in database.query("SELECT session_id,binding_json FROM provider_session_bindings") ?? [] {
            if let id = row["session_id"] as? String, let value = decode(SessionModelBinding.self, row["binding_json"] as? String) { config.sessionBindings[id] = value }
        }
        for row in database.query("SELECT session_id,config_json FROM provider_session_inference_configs") ?? [] {
            if let id = row["session_id"] as? String, let value = decode(SessionInferenceConfig.self, row["config_json"] as? String) { config.sessionInferenceConfigs[id] = value }
        }
        let pins = readAgentLoop(); config.agentLoopModelEntryIds = pins.entries; config.agentLoopGroupIds = pins.groups
        return config
    }

    func migrateFromLegacyJSON(at jsonURL: URL) -> Bool {
        guard isEmpty(), let data = try? Data(contentsOf: jsonURL), let config = try? JSONDecoder().decode(ProviderConfig.self, from: data) else { return false }
        bulkReplace(from: config)
        return true
    }
}
