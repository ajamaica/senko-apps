import CryptoKit
import Foundation
import XCTest

@testable import Senko

enum OwnedThinkingObservations {
    static func level(_ raw: Any?) -> ThinkingLevel {
        ThinkingLevel(rawValue: raw as? String ?? "off")!
    }

    static func format(_ row: [String: Any]) -> ThinkingWireFormat {
        switch row["kind"] as! String {
        case "omit": return .omitEverything
        case "effort": return .reasoningEffort(offValue: row["off"] as? String)
        case "nested": return .reasoningEffortNested(offValue: row["off"] as? String)
        case "deepseek": return .deepSeekSibling
        case "qwenDual": return .qwenDual
        case "qwenRoot": return .qwenRootOnly
        case "anthropic":
            return .anthropicThinking(style: row["adaptive"] as? Bool == true ? .adaptive : .budgetTokens)
        case "geminiBudget":
            return .geminiBudget(
                floor: row["floor"] as? Int ?? 0, canDisable: row["canDisable"] as? Bool ?? false)
        case "geminiLevel": return .geminiThinkingLevel
        case "boolean": return .booleanToggle(path: row["path"] as? String ?? "owned.enabled")
        case "extra": return .extraBodyToggle(path: row["path"] as? String ?? "owned.enabled")
        default:
            let raw = row["values"] as? [String: String] ?? [:]
            let values = Dictionary(uniqueKeysWithValues: raw.map { (level($0.key), $0.value) })
            return .customPath(
                path: row["path"] as? String ?? "owned.level", values: values, offValue: row["off"] as? String
            )
        }
    }

    static func scope(_ row: [String: Any]) -> ThinkingRule.Scope {
        if let pattern = row["pattern"] as? String { return .modelPattern(pattern) }
        return .allModels
    }

    static func echo(_ row: [String: Any]) -> ReasoningEchoPolicy {
        ReasoningEchoPolicy(
            fieldName: row["field"] as? String ?? "owned_reasoning",
            timing: row["timing"] as? String == "never"
                ? .never : (row["timing"] as? String == "afterToolUseOnly" ? .afterToolUseOnly : .everyTurn))
    }

    static func rule(_ row: [String: Any], index: Int) -> ThinkingRule {
        ThinkingRule(
            kind: row["ruleKind"] as? String == "officialVendor"
                ? .officialVendor
                : (row["ruleKind"] as? String == "providerTypeDefault" ? .providerTypeDefault : .custom),
            scope: scope(row), wireFormat: (row["format"] as? [String: Any]).map(format),
            reasoningEcho: (row["echo"] as? [String: Any]).map(echo),
            label: row["label"] as? String ?? "Owned rule \(index)",
            id: row["id"] as? String ?? "owned-rule-\(index)")
    }

    static func echoRecord(_ value: ReasoningEchoPolicy?) -> Any {
        guard let value else { return NSNull() }
        return [
            "field": value.fieldName, "timing": value.timing.rawValue,
            "persistedTiming": value.persistedTiming,
        ]
    }

    static func scopeRecord(_ value: ThinkingRule.Scope) -> [String: Any] {
        [
            "kind": value.persistedKind, "pattern": value.persistedPattern as Any? ?? NSNull(),
            "display": value.displayText,
        ]
    }

    static func ruleRecord(_ value: ThinkingRule) -> [String: Any] {
        [
            "id": value.id, "kind": value.kind.rawValue, "scope": scopeRecord(value.scope),
            "format": value.wireFormat?.persistedJSON as Any? ?? NSNull(),
            "echo": echoRecord(value.reasoningEcho), "label": value.label, "editable": value.isEditable,
        ]
    }

    static func model(_ row: [String: Any]) -> LLMModel {
        var value = LLMModel(
            id: row["model"] as! String, displayName: "Owned model",
            provider: row["provider"] as? String ?? "owned-provider",
            supportsReasoning: row["supports"] as? Bool, reasoningEffortValues: row["declared"] as? [String],
            declaresNoEffortTiers: row["noTiers"] as? Bool)
        value.effortDeclarationIsAuthoritative = row["authoritative"] as? Bool
        return value
    }

    static func observe(_ row: [String: Any]) -> [String: Any] {
        switch row["op"] as! String {
        case "resolve":
            let rules = (row["rules"] as? [[String: Any]] ?? []).enumerated().map {
                rule($0.element, index: $0.offset)
            }
            let context = ThinkingResolveContext(
                modelId: row["model"] as! String, supportsReasoning: row["supports"] as? Bool,
                declaredEffortValues: row["declared"] as? [String],
                declaresNoEffortTiers: row["noTiers"] as? Bool ?? false,
                effortDeclarationIsAuthoritative: row["authoritative"] as? Bool ?? false,
                isXAI: row["xai"] as? Bool ?? false, level: level(row["level"]),
                maxTokens: row["maxTokens"] as? Int ?? 4096,
                isOpenRouter: row["openrouter"] as? Bool ?? false,
                usesUnifiedReasoningEffort: row["unified"] as? Bool ?? false,
                isMistral: row["mistral"] as? Bool ?? false, isDashScope: row["dashscope"] as? Bool ?? false,
                offEffort: row["offEffort"] as? String, userRules: rules)
            var body = row["body"] as? [String: Any] ?? ["owned_preserved": "yes"]
            let trace = ThinkingRuleResolver.apply(to: &body, ctx: context)
            let events = trace.gateEvents.map {
                ["id": $0.id, "evidence": $0.evidence.rawValue, "verdict": $0.verdict, "log": $0.logFragment]
            }
            var agentBody = row["body"] as? [String: Any] ?? ["owned_preserved": "yes"]
            let ownedKey = "independence-owned-thinking-wire-" + UUID().uuidString
            let cache = ThinkingRuleCache.shared
            let before = cache.rules(for: ownedKey)
            if !rules.isEmpty { cache.set(rules, for: ownedKey) }
            defer { if !rules.isEmpty { cache.set(before, for: ownedKey) } }
            OpenAIAgentProvider.injectThinkingParams(
                into: &agentBody, model: model(row), level: level(row["level"]),
                isOpenRouter: context.isOpenRouter, maxTokens: context.maxTokens,
                offEffort: context.offEffort, unifiedReasoningEffort: context.usesUnifiedReasoningEffort,
                isMistral: context.isMistral, isXAI: context.isXAI, isDashScope: context.isDashScope,
                providerInstanceId: rules.isEmpty ? nil : ownedKey)
            if !rules.isEmpty { cache.set(before, for: ownedKey) }
            let cacheRestored = cache.rules(for: ownedKey) == before
            return [
                "agentBody": agentBody, "ownedCacheRestored": cacheRestored, "body": body,
                "builtInRules": ThinkingRuleResolver.builtInRules(for: context).map(ruleRecord),
                "trace": [
                    "label": trace.matchedRuleLabel, "kind": trace.matchedRuleKind.rawValue,
                    "source": trace.formatSource,
                    "format": trace.wireFormat?.persistedJSON as Any? ?? NSNull(), "keys": trace.emittedKeys,
                    "from": trace.clampedFrom as Any? ?? NSNull(), "to": trace.clampedTo as Any? ?? NSNull(),
                    "events": events, "log": trace.logLine,
                ],
            ]
        case "catalog":
            let model = model(row)
            let overrideLevel = (row["overrideLevel"] as? String).map { level($0) }
            let entry = ModelEntry(
                uuid: "owned-entry", providerInstanceId: "owned-provider-instance", model: model,
                overrides: ModelOverrides(
                    supportsReasoning: row["overrideSupports"] as? Bool, maxThinkingLevel: overrideLevel))
            return [
                "declaredMaximum": ThinkingLevelCatalog.declaredMaxLevel(for: model.id)?.rawValue as Any?
                    ?? NSNull(), "modelMaximum": model.catalogMaxThinkingLevel.rawValue,
                "modelLevels": model.selectableThinkingLevels.map(\.rawValue),
                "entryMaximum": entry.effectiveMaxThinkingLevel.rawValue,
                "entryLevels": entry.selectableThinkingLevels.map(\.rawValue),
            ]
        case "provider":
            let model = model(row)
            let provider = OpenAIProvider(
                apiKey: "owned-nonfunctional-test-key", model: model,
                customBaseURL: row["baseURL"] as? String, appendV1Suffix: row["appendV1"] as? Bool ?? true)
            if let value = row["mistral"] as? Bool { provider.isMistral = value }
            return [
                "isMistral": provider.isMistral, "unified": provider.usesUnifiedReasoningEffort,
                "offEffort": OpenAIAgentProvider.explicitOffEffort(
                    for: provider, model: model, level: level(row["level"])) as Any? ?? NSNull(),
                "effort": OpenAIAgentProvider.reasoningEffort(for: model, level: level(row["level"])) as Any?
                    ?? NSNull(), "wireEffort": OpenAIAgentProvider.wireEffort(for: level(row["level"])),
                "clampedEffort": OpenAIAgentProvider.clampEffort(
                    row["effort"] as? String ?? "ultra", to: row["declared"] as? [String]),
            ]
        case "gemini":
            return [
                "resolver": ThinkingRuleResolver.geminiThinkingConfig(
                    modelId: row["model"] as! String, level: level(row["level"])),
                "nativePolicy": ThinkingNativePolicy.gemini(
                    modelId: row["model"] as! String, level: level(row["level"])),
            ]
        case "anthropic":
            let model = model(row)
            let tokens = row["maxTokens"] as? Int ?? 4096
            return [
                "resolver": ThinkingRuleResolver.anthropicThinkingShape(
                    modelId: model.id, supportsReasoning: model.supportsReasoning, level: level(row["level"]),
                    maxTokens: tokens),
                "nativePolicy": ThinkingNativePolicy.anthropic(
                    modelId: model.id, supportsReasoning: model.supportsReasoning, level: level(row["level"]),
                    maxTokens: tokens),
                "budget": AnthropicAgentProvider.thinkingBudget(
                    for: model, maxTokens: tokens, level: level(row["level"])),
                "effort": AnthropicAgentProvider.thinkingEffort(for: level(row["level"])),
                "adaptive": AnthropicProvider.modelUsesAdaptiveThinking(model.id),
                "explicitDisabled": AnthropicProvider.modelAcceptsExplicitThinkingDisabled(model.id),
            ]
        case "format":
            let value = format(row["format"] as! [String: Any])
            let encoded = value.persistedJSON
            return [
                "encoded": encoded, "summary": value.displaySummary,
                "roundTripEqual": ThinkingWireFormat.fromPersistedJSON(encoded) == value,
            ]
        case "decodeFormat":
            let value = ThinkingWireFormat.fromPersistedJSON(row["value"] as! [String: Any])
            return [
                "encoded": value?.persistedJSON as Any? ?? NSNull(),
                "summary": value?.displaySummary as Any? ?? NSNull(),
            ]
        case "scope", "decodeScope":
            let value =
                row["op"] as! String == "scope"
                ? scope(row)
                : ThinkingRule.Scope.fromPersisted(
                    kind: row["kind"] as! String, pattern: row["pattern"] as? String)
            var result = scopeRecord(value)
            result["matches"] = (row["models"] as? [String] ?? []).map { value.matches($0) }
            result["roundTripEqual"] =
                ThinkingRule.Scope.fromPersisted(kind: value.persistedKind, pattern: value.persistedPattern)
                == value
            return result
        case "echo":
            let value = echo(row)
            return [
                "value": echoRecord(value),
                "roundTripEqual": ReasoningEchoPolicy.fromPersisted(
                    field: value.fieldName, timing: value.persistedTiming) == value,
            ]
        case "decodeEcho":
            return [
                "value": echoRecord(
                    ReasoningEchoPolicy.fromPersisted(
                        field: row["field"] as? String, timing: row["timing"] as? String))
            ]
        case "rule":
            return ruleRecord(rule(row, index: 0))
        case "cache":
            let key = "independence-owned-thinking-" + UUID().uuidString
            let cache = ThinkingRuleCache.shared
            let before = cache.rules(for: key)
            defer { cache.set(before, for: key) }
            let values = (row["rules"] as? [[String: Any]] ?? []).enumerated().map {
                rule($0.element, index: $0.offset)
            }
            cache.set(values, for: key)
            let stored = cache.rules(for: key).map(ruleRecord)
            cache.set([], for: key)
            let cleared = cache.rules(for: key).isEmpty
            cache.set(before, for: key)
            return [
                "initialEmpty": before.isEmpty, "stored": stored, "cleared": cleared,
                "restoredRulesEqual": cache.rules(for: key) == before,
            ]
        default: preconditionFailure("Unknown owned observation operation")
        }
    }
}

/// Frozen native observations, shared by the four independently authored test suites.
final class FrozenThinkingContracts: NSObject {
    private final class Corpus: @unchecked Sendable {
        let cases: [[String: Any]]
        let byName: [String: [String: Any]]
        let expected: [String: [String: Any]]
        let methods: [String: [String: [String]]]
        let counts: [String: Int]
        let witnesses: [String: String]

        init() throws {
            guard
                let url = Bundle(for: FrozenThinkingContracts.self).url(
                    forResource: "ThinkingContracts", withExtension: "json")
            else {
                throw NSError(
                    domain: "OwnedThinkingFixture", code: 1,
                    userInfo: [
                        NSLocalizedDescriptionKey: "Frozen thinking fixture is missing from the test bundle"
                    ])
            }
            let data = try Data(contentsOf: url)
            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            guard digest == "2f6a324baead82174fee5c64b6983cf79987d5e5cc619eadbbbf2989679ae9fc" else {
                throw NSError(
                    domain: "OwnedThinkingFixture", code: 2,
                    userInfo: [NSLocalizedDescriptionKey: "Frozen thinking fixture hash changed"])
            }
            let object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
            cases = object["cases"] as! [[String: Any]]
            byName = Dictionary(uniqueKeysWithValues: cases.map { ($0["name"] as! String, $0) })
            expected = object["expected"] as! [String: [String: Any]]
            methods = object["methods"] as! [String: [String: [String]]]
            counts = object["counts"] as! [String: Int]
            witnesses = object["localeWitnesses"] as! [String: String]
        }
    }

    private static let corpus = Result { try Corpus() }

    static func snapshot(suite: String) -> String {
        do {
            let frozen = try corpus.get()
            let witness = ThinkingRule.Scope.allModels.displayText
            let locales = frozen.witnesses.filter { $0.value == witness }.map(\.key)
            guard locales.count == 1, let locale = locales.first else { return "" }
            let names = frozen.cases.filter { $0["suite"] as? String == suite }.map { $0["name"] as! String }
            let rows = Dictionary(uniqueKeysWithValues: names.map { ($0, frozen.expected[locale]![$0]!) })
            let data = try JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys])
            return String(data: data, encoding: .utf8)!
        } catch {
            return ""
        }
    }

    static func verify(
        suite: String, testClass: String, method: String?, snapshot: String? = nil,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        do {
            let frozen = try corpus.get()
            let witness = ThinkingRule.Scope.allModels.displayText
            let locales = frozen.witnesses.filter { $0.value == witness }.map(\.key)
            guard locales.count == 1, let locale = locales.first else {
                XCTFail(
                    "No unique frozen locale for the current public display label", file: file, line: line)
                return
            }
            let expectedRows: [String: Any]
            if let snapshot {
                expectedRows = try JSONSerialization.jsonObject(with: Data(snapshot.utf8)) as! [String: Any]
                let requiredNames = Set(
                    frozen.cases.filter { $0["suite"] as? String == suite }.map { $0["name"] as! String })
                XCTAssertEqual(
                    Set(expectedRows.keys), requiredNames,
                    "Exposed snapshot must contain the complete frozen suite", file: file, line: line)
            } else {
                expectedRows = frozen.expected[locale]!
            }
            let names: [String]
            if let method {
                guard let selected = frozen.methods[testClass]?[method], !selected.isEmpty else {
                    XCTFail(
                        "Missing frozen method assignment: \(testClass).\(method)", file: file, line: line)
                    return
                }
                names = selected
            } else {
                names = frozen.cases.filter { $0["suite"] as? String == suite }.map { $0["name"] as! String }
                XCTAssertEqual(
                    names.count, frozen.counts[suite], "The complete frozen suite must execute", file: file,
                    line: line)
                print("OWNED_THINKING_REPLAY locale=\(locale) suite=\(suite) cases=\(names.count)")
            }
            for name in names {
                guard let input = frozen.byName[name], input["suite"] as? String == suite,
                    let expected = expectedRows[name]
                else {
                    XCTFail("Missing or mismatched frozen row: \(name)", file: file, line: line)
                    continue
                }
                let actual = OwnedThinkingObservations.observe(input)
                let actualBytes = try JSONSerialization.data(withJSONObject: actual, options: [.sortedKeys])
                let expectedBytes = try JSONSerialization.data(
                    withJSONObject: expected, options: [.sortedKeys])
                XCTAssertEqual(
                    actualBytes, expectedBytes, "Frozen native contract: \(name), locale \(locale)",
                    file: file, line: line)
            }
        } catch {
            XCTFail("Frozen thinking contract replay failed: \(error)", file: file, line: line)
        }
    }
}
