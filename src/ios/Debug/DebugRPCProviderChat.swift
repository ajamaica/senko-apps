#if DEBUG
import Foundation

struct DebugRPCErr: Error {
    let code: Int
    let message: String
    init(_ code: Int, _ message: String) { self.code = code; self.message = message }
    var localizedDescription: String { message }
}

@MainActor enum DebugRPCProvider {
    private static var catalog: ProviderConfigStore { .shared }
    private static func required<T>(_ params: [String: Any], _ key: String, as: T.Type = T.self) throws -> T {
        guard let value = params[key] as? T else { throw DebugRPCErr(-32602, "Missing required param: \(key)") }
        return value
    }
    private static func instance(_ id: String) throws -> ProviderInstance {
        guard let value = catalog.instance(for: id) else { throw DebugRPCErr(-32602, "Unknown instanceId: \(id)") }
        return value
    }
    private static func entry(_ id: String) throws -> ModelEntry {
        guard let value = catalog.entry(for: id) else { throw DebugRPCErr(-32602, "Unknown entryId: \(id)") }
        return value
    }
    private static func group(_ id: String) throws -> ModelGroup {
        guard let value = catalog.group(for: id) else { throw DebugRPCErr(-32602, "Unknown groupId: \(id)") }
        return value
    }
    private static func nullable<T>(_ value: T?) -> Any { value.map { $0 as Any } ?? NSNull() }
    private static func date(_ value: Date?) -> Any {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return nullable(value.map { formatter.string(from: $0) })
    }
    private static func hasCredential(_ value: ProviderInstance) -> Bool {
        if value.credentialType == .apiKey { return !(ProviderKeychainHelper.loadAPIKey(instanceId: value.id) ?? "").isEmpty }
        if !(ProviderKeychainHelper.loadOAuthString(instanceId: value.id, account: "manual-oauth-token") ?? "").isEmpty { return true }
        return value.providerType != .apple && value.hasAnyCredential
    }
    private static func instanceJSON(_ value: ProviderInstance) -> [String: Any] {
        var result: [String: Any] = ["id": value.id, "label": value.label, "providerType": value.providerType.rawValue,
            "credentialType": value.credentialType.rawValue, "isEnabled": value.isEnabled, "createdAt": date(value.createdAt),
            "customBaseURL": nullable(value.customBaseURL), "appendV1Suffix": value.appendV1Suffix,
            "hasCredential": hasCredential(value), "modelEntryCount": catalog.entries(for: value.id).count]
        if value.supportsImageEndpointSetting { result["imageEndpointMode"] = value.imageEndpointMode.rawValue }
        if let resolved = value.imageEndpointResolved { result["imageEndpointResolved"] = resolved.rawValue }
        return result
    }
    private static func entryJSON(_ value: ModelEntry) -> [String: Any] {
        ["id": value.id, "modelId": value.baseModel.id, "displayName": value.model.displayName,
         "baseModelDisplayName": value.baseModel.displayName, "isCustom": value.isCustom, "isHidden": value.isHidden,
         "contextWindow": nullable(value.model.contextWindow), "maxOutputTokens": nullable(value.model.maxOutputTokens),
         "supportsReasoning": nullable(value.model.supportsReasoning), "userModifiedAt": date(value.userModifiedAt),
         "overrides": ["displayName": nullable(value.overrides.displayName), "maxOutputTokens": nullable(value.overrides.maxOutputTokens)]]
    }
    private static func groupJSON(_ value: ModelGroup, members: Bool = true) -> [String: Any] {
        var result: [String: Any] = ["id": value.id, "name": value.name, "memberEntryIds": value.memberEntryIds,
            "strategy": value.strategy.rawValue, "fallbackStrategy": value.fallbackStrategy.rawValue,
            "defaultThinkingLevel": nullable(value.defaultThinkingLevel?.rawValue), "contextLimitTokens": nullable(value.contextLimitTokens),
            "isDefault": catalog.defaultPrimaryGroupId == value.id, "inAgentLoop": catalog.agentLoopGroupIds.contains(value.id)]
        if members {
            result["members"] = value.memberEntryIds.compactMap { id -> [String: Any]? in
                guard let member = catalog.entry(for: id) else { return nil }
                return ["entryId": id, "modelId": member.model.id, "displayName": member.model.displayName,
                        "providerLabel": catalog.instance(for: member.providerInstanceId)?.label ?? ""]
            }
        }
        return result
    }
    static func types() -> [String: Any] {
        let configurable: Set<ProviderType> = [.openAI, .gemini, .openRouter, .openAIResponses, .xAI, .kimiCode]
        return ["types": ProviderType.allCases.map { type -> [String: Any] in
            let credentials: [String]
            switch type {
            case .apple, .unsupported: credentials = []
            case .gemini, .antigravity, .kimiCode: credentials = ["oauth"]
            case .openAIResponses: credentials = ["apiKey"]
            default: credentials = ["apiKey", "oauth"]
            }
            return ["id": type.rawValue, "displayName": type.displayName, "supportedCredentials": credentials,
                "customBaseURLSupported": configurable.contains(type), "appendV1SuffixConfigurable": configurable.contains(type),
                "defaultModality": type.defaultModality.rawValue, "builtInModelIds": type.builtInModels.map(\.id)]
        }]
    }
    static func instancesList(includeDisabled: Bool) -> [String: Any] {
        let values = catalog.instances.filter { includeDisabled || $0.isEnabled }.map(instanceJSON)
        return ["instances": values, "count": values.count]
    }
    static func instancesCreate(params p: [String: Any]) throws -> [String: Any] {
        let typeName: String = try required(p, "providerType")
        guard let type = ProviderType(rawValue: typeName) else { throw DebugRPCErr(-32602, "Unknown providerType: \(typeName)") }
        let label: String = try required(p, "label")
        let credentialName = p["credentialType"] as? String ?? "apiKey"
        guard let credential = ProviderCredential(rawValue: credentialName) else { throw DebugRPCErr(-32602, "Unknown credentialType: \(credentialName)") }
        let key = p["apiKey"] as? String ?? ""
        if credential == .apiKey && type != .apple && key.isEmpty { throw DebugRPCErr(-32602, "apiKey is required when credentialType=apiKey") }
        let value = ProviderInstance(label: label, providerType: type, credentialType: credential, isEnabled: p["isEnabled"] as? Bool ?? true,
            customBaseURL: p["customBaseURL"] as? String, appendV1Suffix: p["appendV1Suffix"] as? Bool ?? true)
        if credential == .apiKey && !key.isEmpty { ProviderKeychainHelper.saveAPIKey(key, instanceId: value.id) }
        if let token = p["oauthToken"] as? String, !token.isEmpty { ProviderKeychainHelper.saveOAuthString(token, instanceId: value.id, account: "manual-oauth-token") }
        catalog.addInstance(value)
        return ["instance": instanceJSON(value)]
    }
    static func instancesUpdate(params p: [String: Any]) throws -> [String: Any] {
        let id: String = try required(p, "instanceId")
        var value = try instance(id)
        if let label = p["label"] as? String { value.label = label }
        if let enabled = p["isEnabled"] as? Bool { value.isEnabled = enabled }
        if p.keys.contains("customBaseURL") { value.customBaseURL = p["customBaseURL"] as? String }
        if let append = p["appendV1Suffix"] as? Bool { value.appendV1Suffix = append }
        if let mode = p["imageEndpointMode"] as? String, let parsed = ImageEndpointMode(rawValue: mode) {
            value.imageEndpointMode = parsed
            if parsed != .auto { value.imageEndpointResolved = nil }
        }
        if p.keys.contains("imageEndpointResolved") { value.imageEndpointResolved = (p["imageEndpointResolved"] as? String).flatMap(ImageEndpointMode.init(rawValue:)) }
        if let key = p["apiKey"] as? String {
            if key.isEmpty { ProviderKeychainHelper.deleteAPIKey(instanceId: id) }
            else { ProviderKeychainHelper.saveAPIKey(key, instanceId: id) }
        }
        if let token = p["oauthToken"] as? String {
            if token.isEmpty { ProviderKeychainHelper.deleteOAuthString(instanceId: id, account: "manual-oauth-token") }
            else { ProviderKeychainHelper.saveOAuthString(token, instanceId: id, account: "manual-oauth-token") }
        }
        catalog.updateInstance(value)
        return ["instance": instanceJSON(try instance(id))]
    }
    static func instancesDelete(params p: [String: Any]) throws -> [String: Any] {
        let id: String = try required(p, "instanceId")
        _ = try instance(id)
        guard p["confirm"] as? Bool == true else { throw DebugRPCErr(-32602, "confirm=true required to delete an instance") }
        let entries = catalog.entries(for: id)
        let entryIDs = Set(entries.map(\.id))
        let affected = catalog.config.sessionBindings.values.filter { binding in
            if case .directEntry(let entryID, _) = binding.primarySource { return entryIDs.contains(entryID) }
            return false
        }.count
        catalog.removeInstance(id)
        return ["instanceId": id, "deletedModelEntries": entries.count, "affectedSessionBindings": affected]
    }
    static func modelsList(params p: [String: Any]) throws -> [String: Any] {
        let id: String = try required(p, "instanceId")
        _ = try instance(id)
        let values = catalog.entries(for: id).filter { (p["includeHidden"] as? Bool ?? false) || !$0.isHidden }.map(entryJSON)
        return ["instanceId": id, "entries": values, "count": values.count]
    }
    static func modelsAdd(params p: [String: Any]) throws -> [String: Any] {
        let id: String = try required(p, "instanceId")
        let modelID: String = try required(p, "modelId")
        let owner = try instance(id)
        guard !catalog.entries(for: id).contains(where: { $0.model.id == modelID }) else { throw DebugRPCErr(-32602, "Model with id \(modelID) already exists for this instance") }
        var modality = owner.providerType.defaultModality
        let flags: [(String, ModelModality)] = [("supportsImageInput", .imageInput), ("supportsImageOutput", .imageOutput), ("supportsAudioInput", .audioInput), ("supportsVideoInput", .videoInput), ("supportsPDFInput", .pdfInput)]
        for (key, flag) in flags { if let enabled = p[key] as? Bool { if enabled { modality.insert(flag) } else { modality.remove(flag) } } }
        let model = LLMModel(id: modelID, displayName: p["displayName"] as? String ?? modelID.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ").capitalized, provider: owner.providerType.displayName, modalityOverride: modality,
            contextWindow: p["contextWindow"] as? Int, maxOutputTokens: p["maxOutputTokens"] as? Int, supportsReasoning: p["supportsReasoning"] as? Bool)
        let value = ModelEntry(providerInstanceId: id, model: model, isCustom: true, userModifiedAt: Date())
        catalog.addEntry(value)
        return entryJSON(try entry(value.id))
    }
    static func modelsUpdate(params p: [String: Any]) throws -> [String: Any] {
        let id: String = try required(p, "entryId")
        var value = try entry(id)
        if p["modelId"] is String {
            if value.isCustom { throw DebugRPCErr(-32000, "Renaming custom model IDs is not supported via RPC; delete + add instead.") }
            throw DebugRPCErr(-32602, "built-in model ID is immutable")
        }
        if p.keys.contains("supportsReasoning") { value.overrides.supportsReasoning = p["supportsReasoning"] as? Bool }
        if p.keys.contains("displayName") { value.overrides.displayName = p["displayName"] as? String }
        if p.keys.contains("maxOutputTokens") { value.overrides.maxOutputTokens = p["maxOutputTokens"] as? Int }
        if let hidden = p["isHidden"] as? Bool { value.isHidden = hidden }
        value.userModifiedAt = Date()
        catalog.updateEntry(value)
        return entryJSON(value)
    }
    static func modelsDelete(params p: [String: Any]) throws -> [String: Any] {
        let id: String = try required(p, "entryId")
        let value = try entry(id)
        guard p["confirm"] as? Bool == true else { throw DebugRPCErr(-32602, "confirm=true required") }
        guard value.isCustom else { throw DebugRPCErr(-32602, "built-in entries cannot be deleted; set isHidden=true instead") }
        let affected = catalog.config.sessionBindings.values.filter { binding in
            switch binding.primarySource {
            case .directEntry(let entryID, _): return entryID == id
            case .group(_, let entryID): return entryID == id
            }
        }.count
        catalog.removeEntry(id)
        return ["entryId": id, "deleted": true, "affectedSessionBindings": affected]
    }
    static func modelsSetModality(params p: [String: Any]) throws -> [String: Any] {
        let id: String = try required(p, "entryId")
        let old = try entry(id)
        var modality = old.model.capabilities.supportedModalities
        let flags: [(String, ModelModality)] = [("textInput", .textInput), ("textOutput", .textOutput), ("imageInput", .imageInput), ("imageOutput", .imageOutput), ("audioInput", .audioInput), ("audioOutput", .audioOutput), ("videoInput", .videoInput), ("videoOutput", .videoOutput), ("pdfInput", .pdfInput)]
        for (key, flag) in flags { if let enabled = p[key] as? Bool { if enabled { modality.insert(flag) } else { modality.remove(flag) } } }
        let models = catalog.entries(for: old.providerInstanceId).map { item in
            item.id == id ? item.baseModel.withModalityOverride(modality) : item.baseModel
        }
        catalog.replaceEntries(for: old.providerInstanceId, models: models)
        return entryJSON(try entry(id))
    }
    static func modelsSetAgentLoop(params p: [String: Any]) throws -> [String: Any] {
        let id: String = try required(p, "entryId")
        let enabled: Bool = try required(p, "inLoop")
        _ = try entry(id)
        if enabled { catalog.addAgentLoopEntry(id) } else { catalog.removeAgentLoopEntry(id) }
        return ["entryId": id, "inLoop": enabled]
    }
    static func groupsList(params p: [String: Any]) -> [String: Any] {
        let values = catalog.modelGroups.map { groupJSON($0, members: p["includeMembers"] as? Bool ?? true) }
        return ["groups": values, "count": values.count, "defaultGroupId": nullable(catalog.defaultPrimaryGroupId)]
    }
    static func groupsCreate(params p: [String: Any]) throws -> [String: Any] {
        let name = try required(p, "name", as: String.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw DebugRPCErr(-32602, "name must be non-empty") }
        let value = ModelGroup(name: name, memberEntryIds: (p["memberEntryIds"] as? [String] ?? []).filter { catalog.entry(for: $0) != nil },
            strategy: (p["strategy"] as? String).flatMap(RoutingStrategy.init(rawValue:)) ?? .fallback,
            fallbackStrategy: (p["fallbackStrategy"] as? String).flatMap(FallbackStrategy.init(rawValue:)) ?? .limited,
            defaultThinkingLevel: (p["defaultThinkingLevel"] as? String).flatMap(ThinkingLevel.init(rawValue:)), contextLimitTokens: p["contextLimitTokens"] as? Int)
        catalog.addGroup(value)
        return ["group": groupJSON(catalog.group(for: value.id) ?? value)]
    }
    static func groupsUpdate(params p: [String: Any]) throws -> [String: Any] {
        let id: String = try required(p, "groupId")
        var value = try group(id)
        if let name = p["name"] as? String {
            guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw DebugRPCErr(-32602, "name must be non-empty") }
            value.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let members = p["memberEntryIds"] as? [String] { value.memberEntryIds = members.filter { catalog.entry(for: $0) != nil } }
        if let raw = p["strategy"] as? String, let strategy = RoutingStrategy(rawValue: raw) { value.strategy = strategy }
        if let raw = p["fallbackStrategy"] as? String, let strategy = FallbackStrategy(rawValue: raw) { value.fallbackStrategy = strategy }
        if p.keys.contains("defaultThinkingLevel") { value.defaultThinkingLevel = (p["defaultThinkingLevel"] as? String).flatMap(ThinkingLevel.init(rawValue:)) }
        if p.keys.contains("contextLimitTokens") { value.contextLimitTokens = p["contextLimitTokens"] as? Int }
        catalog.updateGroup(value)
        return ["group": groupJSON(catalog.group(for: id) ?? value)]
    }
    static func groupsDelete(params p: [String: Any]) throws -> [String: Any] {
        let id: String = try required(p, "groupId")
        _ = try group(id)
        guard p["confirm"] as? Bool == true else { throw DebugRPCErr(-32602, "confirm=true required") }
        let wasDefault = catalog.defaultPrimaryGroupId == id
        let affected = catalog.config.sessionBindings.values.filter { binding in
            if case .group(let groupID, _) = binding.primarySource { return groupID == id }
            return false
        }.count
        catalog.removeGroup(id)
        return ["groupId": id, "deleted": true, "wasDefault": wasDefault, "affectedSessionBindings": affected]
    }
    static func groupsSetDefault(params p: [String: Any]) throws -> [String: Any] {
        if p.keys.contains("groupId") && !(p["groupId"] is String) { catalog.defaultPrimaryGroupId = nil }
        else {
            guard let id = p["groupId"] as? String else { throw DebugRPCErr(-32602, "Missing required param: groupId (pass null to clear)") }
            _ = try group(id)
            catalog.defaultPrimaryGroupId = id
        }
        return ["defaultGroupId": nullable(catalog.defaultPrimaryGroupId)]
    }
    static func groupsSetAgentLoop(params p: [String: Any]) throws -> [String: Any] {
        let id: String = try required(p, "groupId")
        let enabled: Bool = try required(p, "inLoop")
        _ = try group(id)
        if enabled { catalog.addAgentLoopGroup(id) } else { catalog.removeAgentLoopGroup(id) }
        return ["groupId": id, "inLoop": enabled]
    }
    static func modelsRefresh(params p: [String: Any]) async throws -> [String: Any] {
        let id: String = try required(p, "instanceId")
        let value = try instance(id)
        let old = Set(catalog.entries(for: id).map { $0.model.id })
        let start = Date()
        await catalog.refreshModels(for: value)
        let current = Set(catalog.entries(for: id).map { $0.model.id })
        return ["instanceId": id, "added": current.subtracting(old).count, "updated": current.intersection(old).count,
                "disappeared": old.subtracting(current).count, "total": current.count, "durationMs": Int(Date().timeIntervalSince(start) * 1000)]
    }
    static func exportInstance(params p: [String: Any]) throws -> [String: Any] {
        let id: String = try required(p, "instanceId")
        let value = try instance(id)
        guard let json = catalog.exportInstanceJSON(id), let data = json.data(using: .utf8), let config = try? JSONSerialization.jsonObject(with: data) else { throw DebugRPCErr(-32000, "Export failed") }
        return ["version": 1, "platform": "ios", "exportedAt": date(Date()), "instanceId": id, "instanceLabel": value.label, "config": config]
    }
    static func importInstance(params p: [String: Any]) throws -> [String: Any] {
        let json: String = try required(p, "configJson")
        guard let data = json.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw DebugRPCErr(-32602, "Invalid configJson — not a JSON object") }
        let config = object["config"] as? [String: Any] ?? object
        let payload = String(data: try JSONSerialization.data(withJSONObject: config), encoding: .utf8)!
        let before = Set(catalog.instances.map(\.id))
        _ = catalog.importInstanceJSON(payload)
        guard let value = catalog.instances.first(where: { !before.contains($0.id) }) else { throw DebugRPCErr(-32000, "Import failed — invalid or unsupported configJson") }
        return ["success": true, "instanceId": value.id, "instanceLabel": value.label, "modelEntryCount": catalog.entries(for: value.id).count]
    }
    private static func ruleJSON(_ value: ThinkingRule) -> [String: Any] {
        ["id": value.id, "kind": value.kind.rawValue, "label": value.label, "editable": value.isEditable,
         "scope": value.scope.persistedKind, "pattern": nullable(value.scope.persistedPattern), "wireFormat": nullable(value.wireFormat?.persistedJSON)]
    }
    static func thinkingRulesList(params p: [String: Any]) async throws -> [String: Any] {
        let id: String = try required(p, "instanceId")
        let custom = await catalog.thinkingRules(for: id)
        return ["instanceId": id, "builtIn": ThinkingRuleResolver.builtInRulesForDisplay(instanceId: id).map(ruleJSON), "custom": custom.map(ruleJSON)]
    }
    static func thinkingRulesAdd(params p: [String: Any]) async throws -> [String: Any] {
        let id: String = try required(p, "instanceId")
        let label: String = try required(p, "label")
        let wire: [String: Any] = try required(p, "wireFormat")
        guard let format = ThinkingWireFormat.fromPersistedJSON(wire) else { throw DebugRPCErr(-32602, "Unrecognized wireFormat: \(wire)") }
        let pattern = p["pattern"] as? String ?? ""
        let scope: ThinkingRule.Scope = pattern.isEmpty ? .allModels : .modelPattern(pattern)
        let rule = ThinkingRule(kind: .custom, scope: scope, wireFormat: format, label: label, id: p["id"] as? String)
        let saved = await catalog.saveThinkingRule(rule, instanceId: id, sortOrder: p["sortOrder"] as? Int ?? 0)
        return ["ok": saved, "instanceId": id, "id": rule.id]
    }
    static func thinkingRulesDelete(params p: [String: Any]) async throws -> [String: Any] {
        let instanceID: String = try required(p, "instanceId")
        let id: String = try required(p, "id")
        let deleted = await catalog.deleteThinkingRule(id: id, instanceId: instanceID)
        return ["ok": deleted, "id": id]
    }
    static func thinkingRulesResolve(params p: [String: Any]) async throws -> [String: Any] {
        let id: String = try required(p, "instanceId")
        let modelID: String = try required(p, "modelId")
        let owner = try instance(id)
        let model = catalog.entries(for: id).first { $0.model.id == modelID }?.model
        let level = (p["level"] as? String).flatMap(ThinkingLevel.init(rawValue:)) ?? .high
        let rules = await catalog.thinkingRules(for: id)
        let url = owner.customBaseURL?.lowercased() ?? ""
        let context = ThinkingResolveContext(modelId: modelID, supportsReasoning: model?.supportsReasoning,
            declaredEffortValues: model?.reasoningEffortValues, declaresNoEffortTiers: model?.declaresNoEffortTiers ?? false,
            effortDeclarationIsAuthoritative: model?.effortDeclarationIsAuthoritative ?? false, isXAI: url.contains("x.ai"),
            level: level, maxTokens: p["maxTokens"] as? Int ?? 8192,
            isOpenRouter: url.contains("openrouter.ai"), usesUnifiedReasoningEffort: url.contains("venice.ai") || url.contains("ark.") || url.contains("volces.com"),
            isMistral: url.contains("mistral.ai"), offEffort: p["offEffort"] as? String, userRules: rules)
        var body: [String: Any] = [:]
        let trace = ThinkingRuleResolver.apply(to: &body, ctx: context)
        var traceJSON: [String: Any] = ["source": trace.formatSource, "rule": trace.matchedRuleLabel, "kind": trace.matchedRuleKind.rawValue,
            "emittedKeys": trace.emittedKeys, "gates": trace.gateEvents.map { ["id": $0.id, "evidence": $0.evidence.rawValue, "verdict": $0.verdict] }]
        if trace.clampedFrom != trace.clampedTo {
            if let from = trace.clampedFrom { traceJSON["clampedFrom"] = from }
            if let to = trace.clampedTo { traceJSON["clampedTo"] = to }
        }
        return ["modelId": modelID, "level": level.rawValue, "body": body, "trace": traceJSON,
            "inputs": ["supportsReasoning": nullable(context.supportsReasoning), "declaredEffortValues": nullable(context.declaredEffortValues),
                "declaresNoEffortTiers": context.declaresNoEffortTiers, "effortDeclarationIsAuthoritative": context.effortDeclarationIsAuthoritative,
                "offEffort": nullable(context.offEffort), "userRuleCount": rules.count,
                "endpoint": ["isOpenRouter": context.isOpenRouter, "isXAI": context.isXAI, "isMistral": context.isMistral, "usesUnifiedReasoningEffort": context.usesUnifiedReasoningEffort]]]
    }
}

import Foundation
import UIKit
import Compression

@MainActor enum DebugRPCChat {
    private static var providers: ProviderConfigStore { .shared }
    private static func need<T>(_ p: [String: Any], _ key: String, _: T.Type = T.self) throws -> T {
        guard let value = p[key] as? T else { throw DebugRPCErr(-32602, "Missing required param: \(key)") }
        return value
    }
    private static func json<T>(_ value: T?) -> Any { value.map { $0 as Any } ?? NSNull() }
    private static func stamp(_ date: Date) -> String {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f.string(from: date)
    }
    private static func changed() { NotificationCenter.default.post(name: .sessionDidUpdate, object: nil) }
    private static func modelName(_ id: String) -> String {
        providers.modelEntries.first(where: { $0.model.id == id })?.model.displayName ?? LLMModel.allModels.first(where: { $0.id == id })?.displayName ?? id
    }
    private static func metadata(_ s: ChatSession) -> [String: Any] {
        ["id": s.id, "title": json(s.title), "modelId": s.modelId, "modelName": modelName(s.modelId), "source": json(s.source), "createdAt": stamp(s.createdAt), "updatedAt": stamp(s.updatedAt)]
    }
    private static func vm(_ id: String, load: Bool = true) async -> AIChatViewModel {
        let result = ViewModelCache.shared.getOrCreate(for: id)
        if load && result.isNew { await result.vm.loadSession() }
        return result.vm
    }
    static func modelsList(params p: [String: Any]) throws -> [String: Any] {
        let entries = providers.modelEntries.compactMap { e -> [String: Any]? in
            guard let owner = providers.instance(for: e.providerInstanceId), (p["includeHidden"] as? Bool ?? false) || !e.isHidden, (p["includeDisabled"] as? Bool ?? false) || owner.isEnabled else { return nil }
            return ["id": e.id, "modelId": e.model.id, "modelName": e.model.displayName, "providerInstanceId": owner.id, "providerInstanceName": owner.label, "providerType": owner.providerType.rawValue,
                    "hidden": e.isHidden, "contextWindow": json(e.model.contextWindow), "maxOutputTokens": json(e.model.maxOutputTokens), "supportsReasoning": json(e.model.supportsReasoning), "supportsImages": e.model.capabilities.supportedModalities.contains(.imageInput)]
        }
        let groups = providers.modelGroups.map { g -> [String: Any] in
            ["id": g.id, "name": g.name, "memberEntryIds": g.memberEntryIds, "strategy": g.strategy.rawValue, "defaultThinkingLevel": json(g.defaultThinkingLevel?.rawValue), "isDefault": providers.defaultPrimaryGroupId == g.id]
        }
        return ["defaultGroupId": json(providers.defaultPrimaryGroupId), "entries": entries, "entryCount": entries.count, "groups": groups, "groupCount": groups.count]
    }
    static func sessionsList(params p: [String: Any]) async -> [String: Any] {
        let sessions = await ChatStore.shared.listSessions()
        let includeEmpty = p["includeEmpty"] as? Bool ?? false
        let limit = min(500, max(1, p["limit"] as? Int ?? 50))
        var rows: [[String: Any]] = []
        for s in sessions {
            if !includeEmpty {
                let count = await ChatStore.shared.messageCount(sessionId: s.id, startDate: nil, endDate: nil)
                if count == 0 { continue }
            }
            var row = metadata(s); row["lastMessagePreview"] = json(s.lastMessage.map { String($0.prefix(200)) }); rows.append(row)
            if rows.count == limit { break }
        }
        return ["count": rows.count, "sessions": rows]
    }
    static func sessionsGet(params p: [String: Any]) async throws -> [String: Any] {
        let id: String = try need(p, "sessionId")
        guard let s = await ChatStore.shared.getSession(id) else { throw DebugRPCErr(-32602, "Session not found") }
        var row = metadata(s)
        if let inference = providers.config.sessionInferenceConfigs[id] { row["thinkingLevel"] = inference.thinkingLevel.rawValue }
        return row
    }
    static func messagesList(params p: [String: Any]) async throws -> [String: Any] {
        let id: String = try need(p, "sessionId")
        let roles = p["roles"] as? [String]
        let messages = await ChatStore.shared.loadMessages(sessionId: id)
        let rows = messages.filter { roles == nil || roles!.contains($0.role.rawValue) }.dropFirst(max(0, p["offset"] as? Int ?? 0)).prefix(min(1000, max(1, p["limit"] as? Int ?? 200))).map { m -> [String: Any] in
            var row: [String: Any] = ["id": m.id, "role": m.role.rawValue, "createdAt": stamp(m.createdAt)]
            var texts: [String] = []; var calls: [[String: Any]] = []; var attachments: [[String: Any]] = []
            for part in m.parts {
                switch part {
                case .text(let text): texts.append(text)
                case .toolUse(let tool): calls.append(["id": tool.toolUseId, "name": tool.name, "input": tool.input])
                case .toolResult(let tool): calls.append(["id": tool.toolUseId, "result": String(tool.output.prefix(2000)), "success": tool.success, "status": tool.status ?? (tool.success ? "success" : "failed")])
                case .mediaRef(let media): attachments.append(["id": media.id, "mime": media.mimeType, "name": media.originalFileName ?? media.relativePath])
                }
            }
            row["content"] = texts.joined()
            if (p["includeTools"] as? Bool ?? true) && !calls.isEmpty { row["toolCalls"] = calls }
            if !attachments.isEmpty { row["attachments"] = attachments }
            return row
        }
        return ["sessionId": id, "count": rows.count, "messages": Array(rows)]
    }
    static func sessionStatus(params p: [String: Any]) async throws -> [String: Any] {
        let id: String = try need(p, "sessionId")
        guard let session = await ChatStore.shared.getSession(id) else { throw DebugRPCErr(-32602, "Session not found") }
        let cached = ViewModelCache.shared.get(for: id)
        var result: [String: Any] = ["sessionId": id, "title": json(session.title), "modelName": modelName(session.modelId), "isRunning": cached?.isProcessing ?? false, "lastMessage": String((cached?.messages.last(where: { $0.role == .assistant }).map { messageText($0) } ?? session.lastMessage ?? "").prefix(280)), "updatedAt": stamp(session.updatedAt)]
        if let cached {
            result["vmMsgCount"] = cached.messages.count
            result["vmBlocks"] = (cached.messages.last(where: { $0.role == .assistant })?.blocks ?? []).enumerated().map { index, block -> [String: Any] in
                var row: [String: Any] = ["index": index, "kind": String(describing: block.kind), "contentLen": block.content.count]
                if case .text = block.kind { row = blockRow(block, index: index); row["hasCachedAttrStr"] = block.cachedAttributedString != nil; row["hasCachedMarkdown"] = block.cachedMarkdown != nil }
                return row
            }
        }
        return result
    }
    private static func messageText(_ message: ChatMessage) -> String {
        let parts = message.blocks.compactMap { block -> String? in if case .text = block.kind { return block.content }; return nil }
        return parts.isEmpty ? message.content : parts.joined(separator: "\n")
    }
    private static func blockRow(_ block: AssistantBlock, index: Int) -> [String: Any] {
        ["index": index, "kind": String(describing: block.kind), "contentLen": block.content.count, "head": String(block.content.prefix(40)), "tail": String(block.content.suffix(40))]
    }
    static func blocksDiff(params p: [String: Any]) async throws -> [String: Any] {
        let id: String = try need(p, "sessionId")
        let messages = await ChatStore.shared.loadMessages(sessionId: id)
        var database: [[String: Any]] = []
        if let end = messages.lastIndex(where: { $0.role == .assistant }) {
            let boundary = messages[..<end].lastIndex { message in
                message.role == .user && message.parts.contains { part in
                    switch part { case .text, .mediaRef: return true; default: return false }
                }
            }
            for message in messages[((boundary ?? -1) + 1)...end] where message.role == .assistant {
                for part in message.parts {
                    switch part {
                    case .text(let text):
                        let clean = RawMessage.stripAttachmentMarkers(RawMessage.stripSystemReminders(text))
                        for content in RawMessage.splitLongAssistantText(clean) { database.append(["rawId": message.id, "sortOrder": message.sortOrder, "rawLen": text.count, "contentLen": content.count, "head": String(content.prefix(40)), "tail": String(content.suffix(40))]) }
                    case .toolUse(let tool): database.append(["rawId": message.id, "sortOrder": message.sortOrder, "kind": "toolUse", "name": tool.name])
                    default: break
                    }
                }
            }
        }
        let cached = ViewModelCache.shared.get(for: id)
        let assistants = cached?.messages.filter { $0.role == .assistant } ?? []
        let blocks = assistants.last?.blocks ?? []
        var textRows: [[String: Any]] = []
        for (index, block) in blocks.enumerated() { if case .text = block.kind { textRows.append(blockRow(block, index: index)) } else { textRows.append(["index": index, "kind": String(describing: block.kind), "toolUseId": block.toolUseId ?? ""]) } }
        return ["sessionId": id, "dbTextBlocks": database, "vmCached": cached != nil, "vmMsgCount": cached?.messages.count ?? -1, "vmAssistantCount": cached == nil ? -1 : assistants.count, "vmTextBlocks": textRows,
                "vmLastAssistantAllBlocks": blocks.enumerated().map { i, b in ["index": i, "id": String(b.id.uuidString.prefix(8)), "kind": String(describing: b.kind), "contentLen": b.content.count] as [String: Any] }, "showThinking": providers.inferenceConfig(for: id)?.thinkingLevel.isEnabled ?? false]
    }
    static func sessionCancel(params p: [String: Any]) throws -> [String: Any] {
        let id: String = try need(p, "sessionId"); let cached = ViewModelCache.shared.get(for: id); let running = cached?.isProcessing ?? false
        if running { cached?.cancel() }
        return ["sessionId": id, "wasRunning": running, "cancelled": running]
    }
    static func thinkingSetExpanded(params p: [String: Any]) throws -> [String: Any] {
        let id: String = try need(p, "sessionId")
        guard let cached = ViewModelCache.shared.get(for: id) else { throw DebugRPCErr(-32602, "No cached VM for session \(id) — open it in the UI first") }
        do {
            for message in cached.messages.reversed() { for block in message.blocks.reversed() { if case .thinking = block.kind {
                let expanded = p["expanded"] as? Bool ?? true
                if expanded { block.flushThinkingBuffer() }
                block.isThinkingExpanded = expanded; block.thinkingUserToggled = true
                return ["sessionId": id, "blockId": String(block.id.uuidString.prefix(8)), "contentLen": block.content.count, "expanded": expanded]
            } } }
        }
        throw DebugRPCErr(-32602, "No thinking block found in session \(id)")
    }
    static func sessionDelete(params p: [String: Any]) async throws -> [String: Any] {
        let id: String = try need(p, "sessionId")
        guard p["confirm"] as? Bool == true else { throw DebugRPCErr(-32602, "confirm=true required") }
        ViewModelCache.shared.get(for: id)?.cancel(); ViewModelCache.shared.remove(sessionId: id)
        await ChatStore.shared.deleteSession(id)
        providers.removeBinding(for: id); providers.removeInferenceConfig(for: id)
        changed(); return ["sessionId": id, "deleted": true]
    }
    static func foldersList(params p: [String: Any]) async throws -> [String: Any] {
        let folders = await ChatStore.shared.listFolders(); let activity = await ChatStore.shared.folderLastActivity()
        var rows: [[String: Any]] = []
        for f in folders { let members = await ChatStore.shared.sessionIdsInFolder(f.id); rows.append(["id": f.id, "name": f.name, "desc": json(f.desc), "origin": f.origin, "pinned": f.isPinned, "memberCount": members.count, "lastActivity": json(activity[f.id]?.timeIntervalSince1970)]) }
        return ["count": rows.count, "folders": rows]
    }
    static func foldersCreate(params p: [String: Any]) async throws -> [String: Any] {
        let name: String = try need(p, "name")
        let f = await ChatStore.shared.createFolder(name: name, icon: nil, color: nil, origin: "manual", desc: p["desc"] as? String)
        changed(); return ["id": f.id, "name": f.name, "desc": json(f.desc)]
    }
    static func foldersMove(params p: [String: Any]) async throws -> [String: Any] {
        let ids: [String] = try need(p, "sessionIds"); let folder = p["folderId"] as? String
        await ChatStore.shared.setFolder(folder, forSessions: ids); changed(); return ["moved": ids.count, "folderId": json(folder)]
    }
    static func foldersDissolve(params p: [String: Any]) async throws -> [String: Any] {
        let id: String = try need(p, "folderId"); let freed = await ChatStore.shared.dissolveFolder(id); changed(); return ["folderId": id, "freedSessions": freed.count]
    }
    private static func folder(_ id: String) async throws -> ChatFolder {
        guard let f = await ChatStore.shared.getFolder(id) else { throw DebugRPCErr(-32602, "Unknown folderId '\(id)'. Use debug.folders.list.") }; return f
    }
    static func foldersGet(params p: [String: Any]) async throws -> [String: Any] {
        let id: String = try need(p, "folderId"); let f = try await folder(id)
        let members = await ChatStore.shared.listSessions().filter { $0.folderId == id }.map { s -> [String: Any] in ["id": s.id, "title": json(s.title), "category": json(s.category), "updatedAt": s.updatedAt.timeIntervalSince1970] }
        return ["id": id, "name": f.name, "desc": json(f.desc), "icon": json(f.icon), "color": json(f.color), "origin": f.origin, "pinned": f.isPinned, "createdAt": f.createdAt.timeIntervalSince1970, "updatedAt": f.updatedAt.timeIntervalSince1970, "memberCount": members.count, "members": members]
    }
    static func foldersRename(params p: [String: Any]) async throws -> [String: Any] {
        let id: String = try need(p, "folderId"); _ = try await folder(id)
        let name = try need(p, "name", String.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw DebugRPCErr(-32602, "name must be non-empty") }
        await ChatStore.shared.renameFolder(id, name: name, desc: p["desc"] as? String); changed(); return ["folderId": id, "name": name]
    }
    static func sessionsBadge(params p: [String: Any]) async throws -> [String: Any] {
        let id: String = try need(p, "sessionId"); let name: String = try need(p, "state")
        guard let state = SessionBadgeState(rawValue: name) else { throw DebugRPCErr(-32602, "Unknown state '\(name)'. Known: paused, iCloudSyncing, unread") }
        let age = p["ageHours"] as? Double ?? 0; SessionBadgeStore.shared.debugSetBadge(state, for: id, enteredAt: Date().addingTimeInterval(-age * 3600)); changed()
        return ["sessionId": id, "state": name, "ageHours": age]
    }
    static func appearanceSet(params p: [String: Any]) async throws -> [String: Any] {
        let mode: Int = try need(p, "mode")
        guard (0...2).contains(mode) else { throw DebugRPCErr(-32602, "mode must be 0(system)/1(light)/2(dark)") }
        UserDefaults.standard.set(mode, forKey: "appearanceMode")
        let style: UIUserInterfaceStyle = mode == 1 ? .light : mode == 2 ? .dark : .unspecified
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) { for window in scene.windows { window.overrideUserInterfaceStyle = style } }
        return ["mode": mode]
    }
    static func sessionsPin(params p: [String: Any]) async throws -> [String: Any] {
        let id: String = try need(p, "sessionId"); let pinned = await ChatStore.shared.toggleSessionPin(id); changed(); return ["sessionId": id, "pinned": pinned]
    }
    static func foldersPin(params p: [String: Any]) async throws -> [String: Any] {
        let id: String = try need(p, "folderId"); let pinned = await ChatStore.shared.toggleFolderPin(id); changed(); return ["folderId": id, "pinned": pinned]
    }
    static func foldersSetAutoGrouping(params p: [String: Any]) async throws -> [String: Any] {
        let enabled: Bool = try need(p, "enabled"); UserDefaults.standard.set(enabled, forKey: "autoGroupingEnabled"); return ["enabled": enabled]
    }
    private static func markerRow(_ m: CompactMarker, summary: Bool = false) -> [String: Any] {
        var row: [String: Any] = ["id": m.id, "version": m.version, "anchorMessageId": json(m.lastCompactedMessageId), "summaryLength": m.summary.count, "compactedCount": m.compactedCount]
        if summary { row["summaryPreview"] = String(m.summary.prefix(200)); row["createdAt"] = stamp(m.createdAt) }
        return row
    }
    static func compactMarkersList(params p: [String: Any]) async throws -> [String: Any] {
        let id: String = try need(p, "sessionId"); let markers = await ChatStore.shared.compactMarkers(sessionId: id)
        return ["sessionId": id, "count": markers.count, "markers": markers.map { m -> [String: Any] in
            var row = markerRow(m, summary: true); row["firstKeptMessageId"] = json(m.firstKeptMessageId)
            if p["includeFullSummary"] as? Bool == true { row["summary"] = m.summary }; return row
        }]
    }
    static func compactBefore(params p: [String: Any]) async throws -> [String: Any] {
        let id: String = try need(p, "sessionId"); let message: String = try need(p, "messageId"); let model = await vm(id)
        await model.loadSession()
        let stored = await ChatStore.shared.loadMessages(sessionId: id)
        let raw = stored.first { $0.id.lowercased() == message.lowercased() }
        let target = model.messages.first { $0.id.uuidString.lowercased() == message.lowercased() } ?? raw.flatMap { item in model.messages.first { $0.sourceSortOrder == item.sortOrder } }
        guard let target else { throw DebugRPCErr(-32602, "messageId '\(message)' not found in session") }
        let uuid = target.id
        let before = await ChatStore.shared.compactMarkers(sessionId: id).count
        var finished = false
        let task = Task {
            await model.compactBefore(uuid, includesBoundary: p["includesBoundary"] as? Bool ?? false, allowDuringProcessing: false)
            finished = true
        }
        let deadline = Date().addingTimeInterval(Double(min(600, max(1, p["waitTimeout"] as? Int ?? 120))))
        defer { if !finished { task.cancel() } }
        while !finished && Date() < deadline { try await Task.sleep(nanoseconds: 25_000_000) }
        guard finished else { throw DebugRPCErr(-32000, "Timed out waiting for compaction") }
        await task.value
        let markers = await ChatStore.shared.compactMarkers(sessionId: id)
        return ["sessionId": id, "messageId": message, "includesBoundary": p["includesBoundary"] as? Bool ?? false, "beforeMarkerCount": before, "afterMarkerCount": markers.count, "wrote": markers.count > before, "latestMarker": json(markers.last.map { markerRow($0) })]
    }
    static func compactRevert(params p: [String: Any]) async throws -> [String: Any] {
        let id: String = try need(p, "sessionId"); let before = await ChatStore.shared.compactMarkers(sessionId: id); let model = await vm(id)
        model.cachedLatestMarker = before.last
        await model.revertCompact(); let after = await ChatStore.shared.compactMarkers(sessionId: id)
        return ["sessionId": id, "beforeMarkerCount": before.count, "afterMarkerCount": after.count, "removedMarkerId": json(before.last?.id), "newLatestMarkerId": json(after.last?.id)]
    }
    static func debugRemoveMessages(params p: [String: Any]) async throws -> [String: Any] {
        let id: String = try need(p, "sessionId"); let model = await vm(id); let before = model.messages.count
        let removed = min(max(0, before - 1), min(10, max(1, p["count"] as? Int ?? 2)))
        model.messages.removeFirst(removed); return ["before": before, "removed": removed, "after": model.messages.count]
    }
    static func deleteFromMessage(params p: [String: Any]) async throws -> [String: Any] {
        let id: String = try need(p, "sessionId"); let model = await vm(id, load: false)
        await model.loadSession()
        let users = model.messages.filter { $0.role == .user }; let index = p["index"] as? Int ?? 0
        guard users.indices.contains(index) else { return ["error": "index \(index) out of range (userBubbles=\(users.count))"] }
        let count = model.messages.count; let history = model.agentHistory.count; model.deleteFromMessage(users[index].id)
        let trailing = model.agentHistory.last
        return ["userBubblesBefore": users.count, "messagesBefore": count, "messagesAfter": model.messages.count, "historyBefore": history, "historyAfter": model.agentHistory.count,
                "trailingHistoryRole": trailing.map { String(describing: $0.role) } ?? "none", "trailingHasToolUse": trailing?.parts.contains(where: { if case .toolUse = $0 { return true }; return false }) ?? false]
    }
    static func prompt(params p: [String: Any]) async throws -> [String: Any] {
        let text: String = try need(p, "prompt")
        let entryID = p["modelEntryId"] as? String; let groupID = p["modelGroupId"] as? String
        guard entryID == nil || groupID == nil else { throw DebugRPCErr(-32602, "modelEntryId and modelGroupId are mutually exclusive") }
        if let entryID, providers.entry(for: entryID) == nil { throw DebugRPCErr(-32602, "Unknown modelEntryId: \(entryID)") }
        if let groupID, providers.group(for: groupID) == nil { throw DebugRPCErr(-32602, "Unknown modelGroupId: \(groupID)") }
        let isNew = p["sessionId"] as? String == nil
        let model: AIChatViewModel
        let id: String
        if let existing = p["sessionId"] as? String { id = existing; model = await vm(existing)
            await model.loadSession() }
        else { model = ViewModelCache.shared.createDraft(); model.sessionSource = "debug"; id = await model.ensureSessionReturningId(); ViewModelCache.shared.cacheDraft(model, sessionId: id) }
        var explicitModelName: String?
        if let entryID, let entry = providers.entry(for: entryID) {
            providers.setBinding(SessionModelBinding(sessionId: id, primarySource: .directEntry(modelEntryId: entryID, compositeKey: entryID)), for: id); model.selectedModel = entry.model; explicitModelName = entry.model.displayName
        } else if let groupID, let group = providers.group(for: groupID) {
            if let selected = ModelGroupRouter.resolve(group: group, sessionId: id, store: providers) ?? group.memberEntryIds.first {
                providers.setBinding(SessionModelBinding(sessionId: id, primarySource: .group(groupId: groupID, resolvedEntryId: selected)), for: id)
                if let entry = providers.entry(for: selected) { model.selectedModel = entry.model; explicitModelName = entry.model.displayName }
            }
        }
        if let raw = p["thinkingLevel"] as? String, let level = ThinkingLevel(rawValue: raw) { model.setThinkingLevel(level) }
        for attachment in p["attachments"] as? [[String: Any]] ?? [] {
            guard let name = attachment["name"] as? String, let encoded = attachment["data"] as? String, let data = Data(base64Encoded: encoded) else { continue }
            model.addDataAttachment(data: data, fileName: name)
        }
        let responseModelName: String
        if let explicitModelName { responseModelName = explicitModelName }
        else if let boundEntry = model.resolveCurrentEntry() { responseModelName = boundEntry.model.displayName }
        else if !model.messages.isEmpty, let stored = await ChatStore.shared.getSession(id) { responseModelName = modelName(stored.modelId) }
        else { responseModelName = model.selectedModel.displayName }
        model.inputText = text; model.send()
        if let raw = p["thinkingLevel"] as? String, let level = ThinkingLevel(rawValue: raw) {
            var inference = providers.inferenceConfig(for: id) ?? SessionInferenceConfig(); inference.thinkingLevel = level; providers.setInferenceConfig(inference, for: id)
        }
        let userID = model.messages.last(where: { $0.role == .user })?.id.uuidString ?? ""
        var result: [String: Any] = ["sessionId": id, "isNewSession": isNew, "modelName": responseModelName, "prompt": text, "userMessageId": userID]
        guard p["wait"] as? Bool == true else { result["status"] = "Running"; result["responseText"] = NSNull(); return result }
        let deadline = Date().addingTimeInterval(Double(min(1800, max(1, p["waitTimeout"] as? Int ?? 600))))
        while model.isProcessing && Date() < deadline { try await Task.sleep(nanoseconds: 100_000_000) }
        result["status"] = model.isProcessing ? "Timeout" : "Completed"
        let last = model.messages.last(where: { $0.role == .assistant }); result["responseText"] = last.map(messageText) ?? ""
        if let usage = last?.usage { result["tokenUsage"] = ["inputTokens": usage.inputTokens, "outputTokens": usage.outputTokens, "cacheCreationTokens": usage.cacheCreationTokens, "cacheReadTokens": usage.cacheReadTokens] }
        else { result["tokenUsage"] = NSNull() }
        return result
    }
    static func simulateLongMessage(params p: [String: Any]) async throws -> [String: Any] {
        let id: String = try need(p, "sessionId")
        guard await ChatStore.shared.getSession(id) != nil else { throw DebugRPCErr(-32602, "Session not found: \(id)") }
        let name = p["role"] as? String ?? "assistant"
        guard let role = MessageRole(rawValue: name) else { throw DebugRPCErr(-32602, "Unknown role: \(name) (expected 'assistant' or 'user')") }
        let text: String
        if let verbatim = p["text"] as? String, !verbatim.isEmpty { text = verbatim }
        else {
            text = stressText(characters: p["charCount"] as? Int ?? 200000, blockSize: p["blockChars"] as? Int ?? 800)
        }
        let stats = await ChatStore.shared.sessionWriteStats(sessionId: id); let order = stats.maxSortOrder + 1; let messageID = UUID().uuidString.lowercased()
        let raw = RawMessage(id: messageID, sessionId: id, role: role, parts: [.text(text)], createdAt: Date(), sortOrder: order)
        await ChatStore.shared.appendMessage(raw); changed()
        guard let saved = await ChatStore.shared.loadSingleMessage(id: messageID) else { throw DebugRPCErr(-32000, "Inserted message could not be read back") }
        return ["messageId": messageID, "sortOrder": saved.sortOrder, "totalChars": text.count, "blockCount": text.components(separatedBy: "\n\n").count, "role": name]
    }
    @MainActor static func measureCompare(params p: [String: Any]) async throws -> [String: Any] {
        let id: String = try need(p, "sessionId"); let width = CGFloat(p["width"] as? Double ?? 370)
        guard let model = ViewModelCache.shared.get(for: id) else { throw DebugRPCErr(-32602, "no cached VM for session (open it in the UI first)") }
        var rows: [[String: Any]] = []
        for message in model.messages where message.role == .assistant {
            for block in message.blocks {
                guard case .text = block.kind, let attributed = block.cachedAttributedString else { continue }
                let text = block.content
                let start = Date()
                let a = SelectableMarkdownTextView(); a.frame.size.width = width
                a.layoutManager.usesFontLeading = false; a.attributedText = attributed
                let heightA = measuredTextHeight(a, width: width)
                let a2 = SelectableMarkdownTextView(); a2.frame.size.width = width
                a2.layoutManager.usesFontLeading = true; a2.attributedText = attributed
                let heightA2 = measuredTextHeight(a2, width: width)
                let elapsedA = Date().timeIntervalSince(start) * 1000
                let startB = Date()
                let heightB = MessageListHeightEstimator.renderedTextHeight(attributed, width: width)
                let elapsedB = Date().timeIntervalSince(startB) * 1000
                rows.append(["n": text.count, "nl": text.filter { $0 == "\n" }.count, "head": String(text.prefix(30)), "code": text.components(separatedBy: "```").count / 2,
                             "hA": heightA, "hA2": heightA2, "hB": heightB, "d": heightB - heightA, "d2": heightB - heightA2, "tA": (elapsedA * 10).rounded() / 10, "tB": (elapsedB * 10).rounded() / 10])
            }
        }
        return ["width": width, "count": rows.count, "rows": rows]
    }
    private static func measuredTextHeight(_ view: UITextView, width: CGFloat) -> CGFloat {
        _ = view.sizeThatFits(CGSize(width: width, height: CGFloat.greatestFiniteMagnitude))
        view.layoutManager.ensureLayout(for: view.textContainer)
        return ceil(view.layoutManager.usedRect(for: view.textContainer).height) + view.textContainerInset.top + view.textContainerInset.bottom
    }
    // Publicly observed synthetic markdown, retained as fixture data; provenance is in the chat replacement suite.
    private static let stressCorpus: String = {
        let encoded = """
xL3pbmRJdib435/CgdYPOWfKefelASWQyAwBBdSmrq76w2oFXUkviUCsSfdoCkUB8xDzhPMkc+3sx66ZXU/pR2uJyCDd72LrsXO+5d1p/3R9ftn/3V9erh/f
/+35H6r/+Oe/ffqP/ev7539u/m7//PP153Pul9/On55PH/cP3z5/uH65nC7n/U+fP72cv15Pl//19/92uXx5+e/39+fX08cvH87Hnz5/vD+/vJzvx6bqD/uX
58tev/fh9C+fl/s8ff4Q/jp9eP56ff6yP7/+dP5yOV9/xke8Oz09f3l++en507/e7e9+Pn/5+fxv509P55+fL3fL9T5d9voBevCfrh++nPafrh8+nOSqd+cP
4Qt3dz89f/hw/bj/cvr5+XS5/nx3d8y96I+f9/Th62V/vuBr/nQ5L9/aP7ycn+Du6Vemu94PUzMf9o98s/dtWx/hrZ9f/v7wuP/0+eXy8/Vp//j0+X19XBon
/JCf+OPpXz8t3fQ53PohNNz59fzzT89Lyz1//pRpaW66+7mqq8P++dNPz0/PT9elkf56/dflEcK1Ttel6e+WW7zchRdzLYo3P8Etz697etT0zZ4+3899Nx24
kegO30JDh8emLy9Nfvq4XI/+eXe3f/j0/PK8P5/Sl6U2uR/qaRkw5+fry8fPT/swhlwHYO8+wl/vm6k64rAMDbjcDEYOvUtinPKQu5w/fvn88z60xXH/uHTp
+3Huj6GBluscd7t3SzOYNiw2B7z3/TQ3S7vD095RR97ReKTRzn2+PO7H0Ex3d/QLvdHSRvALfEd5/rswfOHJqcmXH+CdsOnv+I2hfbGRw6+XTn6IellmTGYc
hVeZ53HpXP9FfBPqaep3asTMJOKh7zoPpu3yfuERPz4vDbG8CbfLTVe949EUJvTnj8sI+by8ZpjL/xR63t4L2vmOmmj/5efPz09namIYA6GNP/70mV8qc0Oe
lPQlvgy3OIy3Rxlf7/t6OMJHw3jkTjvji2buoIPzfMp9Jv3j4/7XX5af7x8///TT6fzTcvuprY46nMIzyAPzZ/Y8Jc/YG4/4Zu/7sTqG7g9fyjV+GFU0qpdJ
gjfn7sNX1bEv90usM0t7foUl/k5GbBjjS0dKr8jw0R6n/SesybQ4+EvLHeGipf48Hffvsm0tLYbrMD8w7jB3ZleCBXV5blnvzOi7wxeEJ6Ghww3Ff8t9lvWW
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
"""
        let input = Data(base64Encoded: encoded, options: .ignoreUnknownCharacters)!
        var output = [UInt8](repeating: 0, count: 202273)
        let count = input.withUnsafeBytes { source in
            output.withUnsafeMutableBufferPointer { destination in
                compression_decode_buffer(destination.baseAddress!, destination.count, source.bindMemory(to: UInt8.self).baseAddress!, input.count, nil, COMPRESSION_ZLIB)
            }
        }
        return String(decoding: output.prefix(count), as: UTF8.self)
    }()
    private static func stressText(characters: Int, blockSize: Int) -> String {
        let requested = max(1, characters)
        if blockSize == 800 {
            let sections = stressCorpus.components(separatedBy: "\n\n")
            let target = max(1, Int(ceil(Double(requested) * Double(stressCorpus.count) / 200000)))
            var selected: [String] = []; var length = 0; var index = 0
            while length < target { let section = sections[index % sections.count]; selected.append(section); length += section.count + (index == 0 ? 0 : 2); index += 1 }
            return selected.joined(separator: "\n\n")
        }
        let pattern = #"```[\s\S]*?```|\$[^$]+\$[.,!?]?|\[[^\]]*\]\([^)]*\)[.,!?]?|\*\*.*?\*\*[.,!?]?|\*[^*]+\*[.,!?]?|`[^`]+`[.,!?]?|\S+"#
        let regex = try! NSRegularExpression(pattern: pattern)
        let source = stressCorpus as NSString
        let tokens = regex.matches(in: stressCorpus, range: NSRange(location: 0, length: source.length)).map { source.substring(with: $0.range) }
        var blocks: [String] = []; var length = 0; var index = 0
        while length < requested {
            var paragraph = ""
            while paragraph.count < max(16, blockSize) { paragraph += (paragraph.isEmpty ? "" : " ") + tokens[index % tokens.count]; index += 1 }
            paragraph = paragraph.prefix(1).uppercased() + paragraph.dropFirst()
            if !paragraph.hasSuffix(".") { paragraph += "." }
            blocks.append(paragraph); length += paragraph.count + 2
        }
        return blocks.joined(separator: "\n\n")
    }
}
#endif
