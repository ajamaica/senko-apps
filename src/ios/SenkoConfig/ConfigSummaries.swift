import Foundation

/// JSON summaries for the read-only `get <topic>` aggregates. Credentials and
/// environment-variable values never appear here.
@MainActor
enum ConfigSummaries {
    private static var store: ProviderConfigStore { .shared }

    static var iso: ISO8601DateFormatter { ConfigAuditEntry.iso }

    private static func optional(_ s: String?) -> ConfigValue { s.map(ConfigValue.string) ?? .null }

    static func provider(_ instance: ProviderInstance) -> ConfigValue {
        .object([
            "id": .string(instance.id),
            "label": .string(instance.label),
            "providerType": .string(instance.providerType.rawValue),
            "credentialType": .string(instance.credentialType.rawValue),
            "isEnabled": .bool(instance.isEnabled),
            "customBaseURL": optional(instance.customBaseURL),
            "appendV1Suffix": .bool(instance.appendV1Suffix),
            "hasVoiceModels": .bool(store.hasVoiceModels(for: instance.id)),
            "imageEndpointMode": .string(instance.imageEndpointMode.rawValue),
        ])
    }

    static func model(_ entry: ModelEntry) -> ConfigValue {
        let instance = store.instance(for: entry.providerInstanceId)
        return .object([
            "entry_id": .string(entry.id),
            "display_name": .string(entry.model.displayName),
            "model_id": .string(entry.baseModel.id),
            "provider_id": .string(entry.providerInstanceId),
            "provider_label": optional(instance?.label),
            "provider_type": optional(instance?.providerType.rawValue),
            "is_custom": .bool(entry.isCustom),
            "is_hidden": .bool(entry.isHidden),
        ])
    }

    static func group(_ group: ModelGroup) -> ConfigValue {
        let members: [ConfigValue] = group.memberEntryIds.map { id in
            guard let entry = store.entry(for: id) else {
                return .object(["entry_id": .string(id), "missing": .bool(true)])
            }
            return .object([
                "entry_id": .string(entry.id),
                "display_name": .string(entry.model.displayName),
                "model_id": .string(entry.baseModel.id),
                "provider_id": .string(entry.providerInstanceId),
                "provider_label": optional(store.instance(for: entry.providerInstanceId)?.label),
            ])
        }
        return .object([
            "id": .string(group.id),
            "name": .string(group.name),
            "strategy": .string(group.strategy.rawValue),
            "fallback_strategy": .string(group.fallbackStrategy.rawValue),
            "default_thinking_level": optional(group.defaultThinkingLevel?.rawValue),
            "context_limit_tokens": group.contextLimitTokens.map(ConfigValue.int) ?? .null,
            "entries": .array(members),
        ])
    }

    static func envVar(_ entry: EnvVarEntry) -> ConfigValue {
        .object([
            "key": .string(entry.key),
            "note": .string(entry.note),
            "created_at": .string(iso.string(from: entry.createdAt)),
        ])
    }

    static func rule(_ rule: ThinkingRule, instanceId: String?) -> ConfigValue {
        var object: [String: ConfigValue] = [
            "label": .string(rule.label),
            "scope": .string(scopeText(rule.scope)),
            "editable": .bool(rule.isEditable),
        ]
        if let format = rule.wireFormat {
            object["wire_format"] = ConfigValue(any: format.persistedJSON)
            object["summary"] = .string(format.displaySummary)
        }
        if let echo = rule.reasoningEcho {
            object["reasoning_echo"] = .object(["field": .string(echo.fieldName), "timing": .string(echo.persistedTiming)])
        }
        if let instanceId {
            object["id"] = .string(rule.id)
            object["path"] = .string("thinkingrules.\(instanceId):\(rule.id)")
        }
        return .object(object)
    }

    static func scopeText(_ scope: ThinkingRule.Scope) -> String {
        switch scope {
        case .allModels: return "all"
        case .modelPattern(let pattern): return pattern
        }
    }

    static func thinkingRules() -> [ConfigValue] {
        var seen = Set<String>()
        return store.instances.compactMap { instance in
            guard seen.insert(instance.id).inserted else { return nil }
            let custom = ThinkingRuleCache.shared.rules(for: instance.id)
            let builtin = ThinkingRuleResolver.builtInRulesForDisplay(instanceId: instance.id)
            guard !custom.isEmpty || !builtin.isEmpty else { return nil }
            return .object([
                "provider": .string(instance.label),
                "provider_id": .string(instance.id),
                "custom": .array(custom.map { rule($0, instanceId: instance.id) }),
                "builtin": .array(builtin.map { rule($0, instanceId: nil) }),
            ])
        }
    }
}
