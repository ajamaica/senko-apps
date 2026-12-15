import Foundation

/// The five dynamic collections: providers, models, groups, thinking rules and
/// environment variables. Each writes through its owning store.
@MainActor
enum ConfigCollections {
    private static var store: ProviderConfigStore { .shared }

    static var all: [ConfigCollection] { [providers, models, groups, thinkingRules, envVars] }

    // MARK: - Payload helpers

    private static func object(_ payload: ConfigValue) throws -> [String: ConfigValue] {
        guard let object = payload.objectValue else { throw ConfigError.typeMismatch(expected: "object") }
        return object
    }

    private static func requiredString(_ object: [String: ConfigValue], _ key: String) throws -> String {
        let value = object[key]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !value.isEmpty else { throw ConfigError.invalidValue("'\(key)' is required") }
        return value
    }

    private static func positiveInt(_ value: ConfigValue?) -> Int? {
        guard let i = value?.intValue ?? value?.doubleValue.map({ Int($0) }), i > 0 else { return nil }
        return i
    }

    /// Resolves a literal secret or a `$$NAME` environment-variable reference.
    static func resolveSecret(_ raw: String) throws -> String {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { throw ConfigError.invalidValue("API key cannot be empty") }
        guard value.hasPrefix("$$") else { return value }
        let name = String(value.dropFirst(2))
        guard let resolved = EnvVarStore.shared.value(forKey: name), !resolved.isEmpty else {
            throw ConfigError.invalidValue("environment variable '\(name)' is not set")
        }
        return resolved
    }

    // MARK: - providers

    private static func instance(_ id: String) throws -> ProviderInstance {
        guard let instance = store.instances.first(where: { $0.id == id }) else {
            throw ConfigError.notFound("provider \(id) no longer exists")
        }
        return instance
    }

    private static func editInstance(_ id: String, _ edit: (inout ProviderInstance) throws -> Void) throws {
        var instance = try instance(id)
        try edit(&instance)
        store.updateInstance(instance)
    }

    static var providers: ConfigCollection {
        ConfigCollection(
            base: "providers", displayName: "Providers",
            removeDenial: "removing a provider may orphan its models and groups; remove it in Settings › Providers",
            ids: { store.instances.map(\.id) },
            fields: { id in
                let p = "providers.\(id)."
                let current = { try instance(id) }
                return [
                    .readOnly(p + "providerType", "Provider type", "Raw provider type.", schema: .plainString) {
                        .string(try current().providerType.rawValue)
                    },
                    .readOnly(p + "credentialType", "Credential type", "apiKey or oauth.", schema: .plainString) {
                        .string(try current().credentialType.rawValue)
                    },
                    ConfigField(path: p + "label", name: "Label", description: "Provider name shown in the app.",
                                schema: .string(max: 200),
                                read: { .string(try current().label) },
                                write: { v in try editInstance(id) { $0.label = v.stringValue ?? "" } }),
                    ConfigField(path: p + "isEnabled", name: "Enabled", description: "Whether the provider is used.",
                                schema: .bool, risk: .sensitive,
                                read: { .bool(try current().isEnabled) },
                                write: { v in try editInstance(id) { $0.isEnabled = v.boolValue ?? true } }),
                    ConfigField(path: p + "customBaseURL", name: "Base URL", description: "Custom API base URL; \"\" uses the default.",
                                schema: .string(max: 1000), risk: .sensitive,
                                read: { .string(try current().customBaseURL ?? "") },
                                write: { v in try editInstance(id) {
                                    let url = v.stringValue ?? ""
                                    $0.customBaseURL = url.isEmpty ? nil : url
                                    $0.imageEndpointResolved = nil
                                } }),
                    ConfigField(path: p + "customUserAgent", name: "User agent", description: "Custom User-Agent for API-key providers; \"\" uses the default.",
                                schema: .string(max: 256),
                                read: { .string(try current().customUserAgent ?? "") },
                                write: { v in try editInstance(id) {
                                    guard $0.credentialType == .apiKey else {
                                        throw ConfigError.invalidValue("customUserAgent only applies to API-key providers")
                                    }
                                    let ua = v.stringValue ?? ""
                                    $0.customUserAgent = ua.isEmpty ? nil : ua
                                } }),
                    ConfigField(path: p + "appendV1Suffix", name: "Append /v1", description: "Append /v1 to the custom base URL.",
                                schema: .bool,
                                read: { .bool(try current().appendV1Suffix) },
                                write: { v in try editInstance(id) {
                                    $0.appendV1Suffix = v.boolValue ?? true
                                    $0.imageEndpointResolved = nil
                                } }),
                    ConfigField(path: p + "imageEndpointMode", name: "Image endpoint", description: "Endpoint used for image generation.",
                                schema: .oneOf(ImageEndpointMode.allCases.map(\.rawValue)),
                                read: { .string(try current().imageEndpointMode.rawValue) },
                                write: { v in try editInstance(id) {
                                    $0.imageEndpointMode = ImageEndpointMode(rawValue: v.stringValue ?? "") ?? .auto
                                    $0.imageEndpointResolved = nil
                                } }),
                    .secret(p + "apiKey", "API key",
                            "Write-only. A literal key or a $$ENV_VAR reference resolved when written. Never read back.") { raw in
                        let instance = try current()
                        let key = try resolveSecret(raw)
                        ProviderKeychainHelper.saveAPIKey(key, instanceId: id)
                        store.updateInstance(instance)
                    },
                    .hidden(p + "oauthToken", "OAuth token"),
                ]
            },
            add: { payload in
                let object = try object(payload)
                let typeRaw = try requiredString(object, "providerType")
                guard let type = ProviderType(rawValue: typeRaw) else {
                    throw ConfigError.invalidValue("providerType must be one of: "
                        + ProviderType.allCases.map(\.rawValue).joined(separator: ", "))
                }
                let label = try requiredString(object, "label")
                guard !store.instances.contains(where: { $0.label == label }) else {
                    throw ConfigError.invalidValue("a provider labelled '\(label)' already exists")
                }
                let key = try object["apiKey"]?.stringValue.map(resolveSecret)
                let baseURL = object["customBaseURL"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
                let instance = ProviderInstance(
                    label: label, providerType: type, credentialType: .apiKey, customBaseURL: baseURL,
                    appendV1Suffix: object["appendV1Suffix"]?.boolValue ?? true,
                    imageEndpointMode: object["imageEndpointMode"]?.stringValue.flatMap(ImageEndpointMode.init) ?? .auto)
                // The key goes in first: adding the instance triggers a model refresh that needs it.
                if let key { ProviderKeychainHelper.saveAPIKey(key, instanceId: instance.id) }
                store.addInstance(instance)
                return instance.id
            })
    }

    // MARK: - models

    static let modalityNames: [(String, ModelModality)] = [
        ("text_input", .textInput), ("text_output", .textOutput), ("image_input", .imageInput),
        ("pdf_input", .pdfInput), ("audio_input", .audioInput), ("video_input", .videoInput),
        ("image_output", .imageOutput), ("audio_output", .audioOutput), ("video_output", .videoOutput),
    ]

    private static func names(_ modalities: ModelModality) -> ConfigValue {
        .array(modalityNames.filter { modalities.contains($0.1) }.map { .string($0.0) })
    }

    private static func entry(_ id: String) throws -> ModelEntry {
        guard let entry = store.modelEntries.first(where: { $0.id == id }) else {
            throw ConfigError.notFound("model entry \(id) no longer exists")
        }
        return entry
    }

    private static func editEntry(_ id: String, _ edit: (inout ModelEntry) throws -> Void) throws {
        var entry = try entry(id)
        try edit(&entry)
        entry.userModifiedAt = Date()
        store.updateEntry(entry)
    }

    static var models: ConfigCollection {
        ConfigCollection(
            base: "models", displayName: "Models",
            ids: { store.modelEntries.map(\.id) },
            fields: { id in
                let p = "models.\(id)."
                let current = { try entry(id) }
                return [
                    .readOnly(p + "providerInstanceId", "Provider", "Provider instance id.", schema: .plainString) {
                        .string(try current().providerInstanceId)
                    },
                    .readOnly(p + "modelId", "Model id", "Model id reported by the provider.", schema: .plainString) {
                        .string(try current().baseModel.id)
                    },
                    .readOnly(p + "isCustom", "Custom", "True for models added by hand.", schema: .bool) {
                        .bool(try current().isCustom)
                    },
                    ConfigField(path: p + "displayName", name: "Display name", description: "Name shown in the app; \"\" restores the provider's name.",
                                schema: .string(max: 200),
                                read: { let e = try current(); return .string(e.overrides.displayName ?? e.baseModel.displayName) },
                                write: { v in try editEntry(id) {
                                    let name = v.stringValue ?? ""
                                    $0.overrides.displayName = (name.isEmpty || name == $0.baseModel.displayName) ? nil : name
                                } }),
                    ConfigField(path: p + "maxOutputTokens", name: "Max output tokens", description: "Output token cap; 0 clears the override.",
                                schema: .int(min: 0, max: 1_000_000), risk: .sensitive,
                                read: { let e = try current(); return .int(e.overrides.maxOutputTokens ?? e.baseModel.maxOutputTokens ?? 0) },
                                write: { v in try editEntry(id) {
                                    let n = v.intValue ?? 0
                                    $0.overrides.maxOutputTokens = n == 0 ? nil : n
                                } }),
                    ConfigField(path: p + "isHidden", name: "Hidden", description: "Hide the model from pickers.",
                                schema: .bool, risk: .sensitive,
                                read: { .bool(try current().isHidden) },
                                write: { v in try editEntry(id) { $0.isHidden = v.boolValue ?? false } }),
                    .readOnly(p + "modalities", "Modalities", "Effective modalities.", schema: .array(.plainString)) {
                        names(try current().model.capabilities.supportedModalities)
                    },
                    ConfigField(path: p + "modalitiesOverride", name: "Modalities override",
                                description: "Override modalities (" + modalityNames.map(\.0).joined(separator: ", ") + "); [] or null clears it.",
                                schema: .optional(.array(.plainString)), risk: .sensitive,
                                read: { try current().overrides.modalityOverride.map(names) ?? .array([]) },
                                write: { v in
                                    var set: ModelModality = []
                                    for name in (v.arrayValue ?? []).compactMap(\.stringValue) {
                                        guard let m = modalityNames.first(where: { $0.0 == name })?.1 else {
                                            throw ConfigError.invalidValue("unknown modality '\(name)'")
                                        }
                                        set.insert(m)
                                    }
                                    try editEntry(id) { $0.overrides.modalityOverride = set.isEmpty ? nil : set }
                                }),
                    .readOnly(p + "contextWindow", "Context window", "Effective context window in tokens.", schema: .int(min: nil, max: nil)) {
                        .int(try current().model.contextWindowTokens)
                    },
                    ConfigField(path: p + "contextWindowOverride", name: "Context window override", description: "Context window override; 0 clears it.",
                                schema: .int(min: 0, max: 10_000_000), risk: .sensitive,
                                read: { .int(try current().overrides.contextWindow ?? 0) },
                                write: { v in try editEntry(id) {
                                    let n = v.intValue ?? 0
                                    $0.overrides.contextWindow = n == 0 ? nil : n
                                } }),
                    .readOnly(p + "supportsTools", "Supports tools", "True when the model outputs text.", schema: .bool) {
                        .bool(try current().model.capabilities.supportedModalities.contains(.textOutput))
                    },
                    .readOnly(p + "supportsVision", "Supports vision", "True when the model accepts images.", schema: .bool) {
                        .bool(try current().model.capabilities.supportedModalities.contains(.imageInput))
                    },
                ]
            },
            add: { payload in
                let object = try object(payload)
                let instanceId = try requiredString(object, "instance_id")
                guard let instance = store.instances.first(where: { $0.id == instanceId }) else {
                    throw ConfigError.invalidValue("provider instance '\(instanceId)' does not exist")
                }
                let modelId = try requiredString(object, "model_id")
                let display = object["display_name"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 } ?? modelId
                let label = instance.label.trimmingCharacters(in: .whitespacesAndNewlines)
                let model = LLMModel(id: modelId, displayName: display,
                                     provider: label.isEmpty ? instance.providerType.displayName : instance.label,
                                     contextWindow: positiveInt(object["context_window"]),
                                     maxOutputTokens: positiveInt(object["max_output_tokens"]),
                                     supportsReasoning: object["supports_reasoning"]?.boolValue)
                let entry = ModelEntry(providerInstanceId: instanceId, model: model, isCustom: true, isHidden: false,
                                       userModifiedAt: Date())
                guard store.addEntry(entry) else {
                    throw ConfigError.invalidValue("model '\(modelId)' already exists for this provider")
                }
                return entry.id
            },
            remove: { id in
                let entry = try entry(id)
                guard entry.isCustom else {
                    throw ConfigError.permissionDenied("only custom models can be removed; hide API-reported models with isHidden instead")
                }
                store.removeEntry(id)
            })
    }

    // MARK: - groups

    private static let groupLevels = [""] + ThinkingLevel.allCases.map(\.rawValue)

    private static func editGroup(_ id: String, _ edit: (inout ModelGroup) throws -> Void) throws {
        guard var group = store.group(for: id) else { throw ConfigError.notFound("group \(id) no longer exists") }
        try edit(&group)
        store.updateGroup(group)
    }

    static var groups: ConfigCollection {
        ConfigCollection(
            base: "groups", displayName: "Model groups",
            ids: { store.modelGroups.map(\.id) },
            fields: { id in
                let p = "groups.\(id)."
                let current = { () throws -> ModelGroup in
                    guard let group = store.group(for: id) else { throw ConfigError.notFound("group \(id) no longer exists") }
                    return group
                }
                return [
                    ConfigField(path: p + "name", name: "Name", description: "Group name.", schema: .string(max: 200),
                                read: { .string(try current().name) },
                                write: { v in try editGroup(id) { $0.name = v.stringValue ?? "" } }),
                    ConfigField(path: p + "strategy", name: "Strategy", description: "How requests are routed across members.",
                                schema: .oneOf(["fallback", "loadBalance"]), risk: .sensitive,
                                read: { .string(try current().strategy.rawValue) },
                                write: { v in try editGroup(id) { $0.strategy = RoutingStrategy(rawValue: v.stringValue ?? "") ?? .fallback } }),
                    ConfigField(path: p + "fallbackStrategy", name: "Fallback", description: "Which errors move to the next member.",
                                schema: .oneOf(["limited", "always"]), risk: .sensitive,
                                read: { .string(try current().fallbackStrategy.rawValue) },
                                write: { v in try editGroup(id) { $0.fallbackStrategy = FallbackStrategy(rawValue: v.stringValue ?? "") ?? .limited } }),
                    ConfigField(path: p + "defaultThinkingLevel", name: "Default thinking", description: "Thinking level for new chats on this group; \"\" means none.",
                                schema: .oneOf(groupLevels),
                                read: { .string(try current().defaultThinkingLevel?.rawValue ?? "") },
                                write: { v in try editGroup(id) { $0.defaultThinkingLevel = ThinkingLevel(rawValue: v.stringValue ?? "") } }),
                    ConfigField(path: p + "contextLimitTokens", name: "Context limit", description: "Context window cap in tokens; 0 means none.",
                                schema: .int(min: 0, max: 4_000_000), risk: .sensitive,
                                read: { .int(try current().contextLimitTokens ?? 0) },
                                write: { v in try editGroup(id) {
                                    let n = v.intValue ?? 0
                                    $0.contextLimitTokens = n == 0 ? nil : n
                                } }),
                    ConfigField(path: p + "entries", name: "Members", description: "Ordered model entry ids. Every id must exist.",
                                schema: .array(.plainString), risk: .sensitive,
                                read: { .array(try current().memberEntryIds.map { .string(store.normalizeEntryRef($0)) }) },
                                write: { v in
                                    var ids: [String] = []
                                    for ref in (v.arrayValue ?? []).compactMap(\.stringValue) {
                                        guard let entry = store.entry(for: store.normalizeEntryRef(ref)) else {
                                            throw ConfigError.invalidValue("model entry '\(ref)' does not exist")
                                        }
                                        ids.append(entry.id)
                                    }
                                    try editGroup(id) { $0.memberEntryIds = ids }
                                }),
                ]
            },
            add: { payload in
                let object = try object(payload)
                let name = try requiredString(object, "name")
                let members = (object["entries"] ?? object["members"])?.arrayValue?.compactMap(\.stringValue) ?? []
                let group = ModelGroup(
                    name: name,
                    memberEntryIds: members.map { store.normalizeEntryRef($0) },
                    strategy: object["strategy"]?.stringValue.flatMap(RoutingStrategy.init) ?? .fallback,
                    fallbackStrategy: object["fallback_strategy"]?.stringValue.flatMap(FallbackStrategy.init) ?? .limited,
                    defaultThinkingLevel: object["default_thinking_level"]?.stringValue.flatMap(ThinkingLevel.init),
                    contextLimitTokens: positiveInt(object["context_limit_tokens"]))
                store.addGroup(group)
                return group.id
            },
            remove: { id in
                guard store.group(for: id) != nil else { throw ConfigError.notFound("group \(id) does not exist") }
                store.removeGroup(id)
            })
    }

    // MARK: - thinking rules

    static let wireFormatKinds = [
        "anthropicThinking", "booleanToggle", "customPath", "deepSeekSibling", "extraBodyToggle", "geminiBudget",
        "geminiThinkingLevel", "omitEverything", "qwenDual", "qwenRootOnly", "reasoningEffort", "reasoningEffortNested",
    ]

    /// `<instanceId>:<ruleId>`, split on the first colon.
    private static func splitRuleId(_ childId: String) -> (instance: String, rule: String)? {
        guard let colon = childId.firstIndex(of: ":") else { return nil }
        return (String(childId[..<colon]), String(childId[childId.index(after: colon)...]))
    }

    static func parseWireFormat(_ value: ConfigValue) throws -> ThinkingWireFormat {
        guard let object = value.objectValue else { throw ConfigError.typeMismatch(expected: "object") }
        guard let format = ThinkingWireFormat.fromPersistedJSON(object.mapValues(\.foundationValue)) else {
            throw ConfigError.invalidValue("wireFormat must be an object whose kind is one of: "
                + wireFormatKinds.joined(separator: ", "))
        }
        return format
    }

    static func parseEcho(field: String?, timing: String?) throws -> ReasoningEchoPolicy? {
        guard let field, !field.isEmpty else { return nil }
        let t: ReasoningEchoPolicy.Timing
        switch timing ?? "afterToolUseOnly" {
        case "everyTurn": t = .everyTurn
        case "afterToolUseOnly": t = .afterToolUseOnly
        case "never": t = .never
        case let other: throw ConfigError.invalidValue("timing '\(other)' must be everyTurn, afterToolUseOnly or never")
        }
        return ReasoningEchoPolicy(fieldName: field, timing: t)
    }

    private static func scope(_ text: String) -> ThinkingRule.Scope {
        text == "all" || text.isEmpty ? .allModels : .modelPattern(text)
    }

    /// Edits a cached custom rule in place (keeping its position) and persists it in the background.
    private static func editRule(_ childId: String, _ edit: (inout ThinkingRule) throws -> Void) throws {
        guard let ids = splitRuleId(childId) else { throw ConfigError.notFound("thinking rule \(childId)") }
        var rules = ThinkingRuleCache.shared.rules(for: ids.instance)
        guard let index = rules.firstIndex(where: { $0.id == ids.rule }) else {
            throw ConfigError.notFound("thinking rule \(childId) no longer exists")
        }
        try edit(&rules[index])
        let rule = rules[index]
        ThinkingRuleCache.shared.set(rules, for: ids.instance)
        Task { await store.saveThinkingRule(rule, instanceId: ids.instance, sortOrder: index) }
    }

    static func reorderThinkingRules(instanceId: String, _ value: ConfigValue) throws {
        let order = (value.arrayValue ?? []).compactMap(\.stringValue)
        let rules = ThinkingRuleCache.shared.rules(for: instanceId)
        guard order.count == rules.count, Set(order) == Set(rules.map(\.id)) else {
            throw ConfigError.invalidValue("order must list each of this provider's custom rule ids exactly once: "
                + rules.map(\.id).joined(separator: ", "))
        }
        let reordered = order.compactMap { id in rules.first { $0.id == id } }
        ThinkingRuleCache.shared.set(reordered, for: instanceId)
        Task { await store.reorderThinkingRules(instanceId: instanceId, orderedIds: order) }
    }

    static var thinkingRules: ConfigCollection {
        ConfigCollection(
            base: "thinkingrules", displayName: "Thinking rules",
            ids: {
                store.instances.flatMap { instance in
                    ThinkingRuleCache.shared.rules(for: instance.id).filter(\.isEditable).map { "\(instance.id):\($0.id)" }
                }
            },
            fields: { childId in
                let p = "thinkingrules.\(childId)."
                let current = { () throws -> ThinkingRule in
                    guard let ids = splitRuleId(childId),
                          let rule = ThinkingRuleCache.shared.rules(for: ids.instance).first(where: { $0.id == ids.rule }) else {
                        throw ConfigError.notFound("thinking rule \(childId) no longer exists")
                    }
                    return rule
                }
                return [
                    ConfigField(path: p + "label", name: "Label", description: "Rule name.", schema: .string(max: 200),
                                read: { .string(try current().label) },
                                write: { v in
                                    let label = (v.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                                    guard !label.isEmpty else { throw ConfigError.invalidValue("label cannot be empty") }
                                    try editRule(childId) { $0.label = label }
                                }),
                    ConfigField(path: p + "scope", name: "Scope", description: "\"all\" or a model-id pattern where * is a wildcard.",
                                schema: .string(max: 200), risk: .sensitive,
                                read: { .string(ConfigSummaries.scopeText(try current().scope)) },
                                write: { v in try editRule(childId) { $0.scope = scope(v.stringValue ?? "all") } }),
                    ConfigField(path: p + "wireFormat", name: "Wire format",
                                description: "Object {\"kind\": …} as stored by thinking-rule persistence. kind is one of: " + wireFormatKinds.joined(separator: ", ") + ".",
                                schema: .json, risk: .sensitive,
                                read: { try current().wireFormat.map { ConfigValue(any: $0.persistedJSON) } ?? .null },
                                write: { v in
                                    let format = try parseWireFormat(v)
                                    try editRule(childId) { $0.wireFormat = format }
                                }),
                    ConfigField(path: p + "reasoningEcho", name: "Reasoning echo",
                                description: "{\"field\": <name>, \"timing\": \"everyTurn\"|\"afterToolUseOnly\"|\"never\"}; null turns echo off.",
                                schema: .json,
                                read: {
                                    guard let echo = try current().reasoningEcho else { return .null }
                                    return .object(["field": .string(echo.fieldName), "timing": .string(echo.persistedTiming)])
                                },
                                write: { v in
                                    let echo: ReasoningEchoPolicy?
                                    if v.isNull {
                                        echo = nil
                                    } else {
                                        guard let object = v.objectValue else { throw ConfigError.typeMismatch(expected: "object or null") }
                                        guard let field = object["field"]?.stringValue, !field.isEmpty else {
                                            throw ConfigError.invalidValue("reasoningEcho.field is required")
                                        }
                                        echo = try parseEcho(field: field, timing: object["timing"]?.stringValue)
                                    }
                                    try editRule(childId) { $0.reasoningEcho = echo }
                                }),
                    .readOnly(p + "provider", "Provider", "Provider the rule belongs to.", schema: .plainString) {
                        let instanceId = splitRuleId(childId)?.instance ?? childId
                        guard let instance = store.instance(for: instanceId) else { return .string(instanceId) }
                        return .string("\(instance.label) (\(instanceId))")
                    },
                ]
            },
            add: { payload in
                let object = try object(payload)
                let instanceId = try requiredString(object, "provider")
                guard store.instances.contains(where: { $0.id == instanceId }) else {
                    throw ConfigError.invalidValue("provider instance '\(instanceId)' does not exist")
                }
                let label = try requiredString(object, "label")
                guard let formatValue = object["wire_format"] else { throw ConfigError.invalidValue("'wire_format' is required") }
                let format = try parseWireFormat(formatValue)
                let echo = try parseEcho(field: object["reasoning_echo_field"]?.stringValue,
                                         timing: object["reasoning_echo_timing"]?.stringValue)
                let rule = ThinkingRule(kind: .custom, scope: scope(object["scope"]?.stringValue ?? "all"),
                                        wireFormat: format, reasoningEcho: echo, label: label)
                var rules = ThinkingRuleCache.shared.rules(for: instanceId)
                let position = Swift.min(Swift.max(object["position"]?.intValue ?? 0, 0), rules.count)
                rules.insert(rule, at: position)
                ThinkingRuleCache.shared.set(rules, for: instanceId)
                let order = rules.map(\.id)
                Task {
                    await store.saveThinkingRule(rule, instanceId: instanceId, sortOrder: position)
                    await store.reorderThinkingRules(instanceId: instanceId, orderedIds: order)
                }
                return "\(instanceId):\(rule.id)"
            },
            remove: { childId in
                guard let ids = splitRuleId(childId) else { throw ConfigError.notFound("thinking rule \(childId)") }
                guard !ids.rule.hasPrefix("builtin:") else {
                    throw ConfigError.permissionDenied("built-in thinking rules cannot be removed; add a custom rule above them instead")
                }
                var rules = ThinkingRuleCache.shared.rules(for: ids.instance)
                guard let index = rules.firstIndex(where: { $0.id == ids.rule }) else {
                    throw ConfigError.notFound("thinking rule \(childId) does not exist")
                }
                rules.remove(at: index)
                ThinkingRuleCache.shared.set(rules, for: ids.instance)
                Task { await store.deleteThinkingRule(id: ids.rule, instanceId: ids.instance) }
            })
    }

    // MARK: - envvars

    static var envVars: ConfigCollection {
        ConfigCollection(
            base: "envvars", displayName: "Environment variables",
            addDenial: "the agent cannot create environment variables; send the user senko://settings/environments?create_key=<NAME> so they enter the value themselves",
            ids: { EnvVarStore.shared.entries.map(\.key) },
            fields: { key in
                let p = "envvars.\(key)."
                let current = { () throws -> EnvVarEntry in
                    guard let entry = EnvVarStore.shared.entries.first(where: { $0.key == key }) else {
                        throw ConfigError.notFound("environment variable \(key) no longer exists")
                    }
                    return entry
                }
                return [
                    .readOnly(p + "createdAt", "Created", "When the variable was created.", schema: .plainString) {
                        .string(ConfigSummaries.iso.string(from: try current().createdAt))
                    },
                    ConfigField(path: p + "note", name: "Note", description: "Free-text note. Never touches the value.",
                                schema: .string(max: 500),
                                read: { .string(try current().note) },
                                write: { v in EnvVarStore.shared.updateNote(id: try current().id, note: v.stringValue ?? "") }),
                    .hidden(p + "value", "Value"),
                ]
            },
            remove: { key in
                guard let entry = EnvVarStore.shared.entries.first(where: { $0.key == key }) else {
                    throw ConfigError.notFound("environment variable \(key) does not exist")
                }
                EnvVarStore.shared.delete(id: entry.id)
            })
    }
}
