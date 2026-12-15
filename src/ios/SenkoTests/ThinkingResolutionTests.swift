import Foundation
import XCTest
#if !SWIFT_PACKAGE
@testable import Senko
#endif

final class ThinkingResolutionTests: XCTestCase {
    private func context(_ id: String = "custom", level: ThinkingLevel = .high,
                         format: ThinkingWireFormat? = nil) -> ThinkingResolveContext {
        var c = ThinkingResolveContext(modelId: id, supportsReasoning: true, declaredEffortValues: nil,
                                       level: level, maxTokens: 8192, isOpenRouter: false,
                                       usesUnifiedReasoningEffort: false, isMistral: false, offEffort: "none")
        if let format { c.userRules = [rule("chosen", format)] }
        return c
    }
    private func rule(_ label: String, _ format: ThinkingWireFormat?, scope: ThinkingRule.Scope = .allModels) -> ThinkingRule {
        ThinkingRule(kind: .custom, scope: scope, wireFormat: format, label: label, id: label)
    }
    private func json(_ object: [String: Any]) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), as: UTF8.self)
    }

    func testFirstMatchingNilFormatUsesDefaultInsteadOfLaterRules() {
        var c = context(); c.isMistral = true
        c.userRules = [rule("miss", .omitEverything, scope: .modelPattern("other*")),
                       rule("winner", nil), rule("later", .omitEverything)]
        var body: [String: Any] = [:]
        let trace = ThinkingRuleResolver.apply(to: &body, ctx: c)
        XCTAssertEqual(body["reasoning_effort"] as? String, "high")
        XCTAssertEqual(trace.matchedRuleLabel, "winner")
        XCTAssertEqual(trace.matchedRuleKind, .custom)
        XCTAssertEqual(trace.formatSource, "providerTypeDefault")
        XCTAssertEqual(trace.wireFormat, .reasoningEffort(offValue: "none"))
    }

    func testBuiltInPriorityScopeAndIdentity() {
        var c = context(); c.isMistral = true; c.isOpenRouter = true
        c.isDashScope = true; c.usesUnifiedReasoningEffort = true
        let rules = ThinkingRuleResolver.builtInRules(for: c)
        XCTAssertEqual(rules.map(\.label), ["mistral-official", "openrouter"]
            + Array(repeating: "openai-native", count: 5)
            + ["qwen-dashscope", "unified-gateway(ark|azure|venice)", "deepseek-v4-official", "openai-compatible-default"])
        XCTAssertEqual(Set(rules.map(\.id)).count, rules.count)
        XCTAssertEqual(rules[0].reasoningEcho?.timing, .never)
        XCTAssertEqual(rules[9].reasoningEcho?.timing, .afterToolUseOnly)
        XCTAssertEqual(rules.last?.scope, .allModels)
        for id in ["gpt-5.6", "qwen-3", "deepseek-v4", "custom"] {
            c.modelId = id
            var body: [String: Any] = [:]
            XCTAssertEqual(ThinkingRuleResolver.apply(to: &body, ctx: c).matchedRuleLabel, "mistral-official")
        }
    }

    func testDecisionCanApplyToSeparateBodiesAndOnlyReplacesSpecifiedRoots() throws {
        let decision = ThinkingEmission.decide(.deepSeekSibling, context: context())
        var a: [String: Any] = ["messages": ["keep"], "thinking": ["old": 1], "reasoning_effort": "low"]
        var b: [String: Any] = ["model": "other"]
        decision.apply(to: &a); decision.apply(to: &b)
        XCTAssertEqual(try json(a), #"{"messages":["keep"],"reasoning_effort":"high","thinking":{"type":"enabled"}}"#)
        XCTAssertEqual(try json(b), #"{"model":"other","reasoning_effort":"high","thinking":{"type":"enabled"}}"#)
        XCTAssertEqual(decision.requested, "high")
        XCTAssertEqual(decision.resolved, "high")
    }

    func testOmissionPreservesExistingFieldsAndTraceOnlyReportsAddedRoots() throws {
        var c = context(format: .omitEverything)
        var body: [String: Any] = ["reasoning_effort": "prior", "thinking": ["keep": true]]
        let before = try json(body)
        XCTAssertTrue(ThinkingRuleResolver.apply(to: &body, ctx: c).emittedKeys.isEmpty)
        XCTAssertEqual(try json(body), before)
        c.userRules = [rule("nested", .reasoningEffortNested(offValue: "ignored"))]
        body["reasoning"] = ["old": 1]
        let trace = ThinkingRuleResolver.apply(to: &body, ctx: c)
        XCTAssertTrue(trace.emittedKeys.isEmpty)
        XCTAssertEqual(body["reasoning"] as? [String: String], ["effort": "high"])
        XCTAssertEqual(body["reasoning_effort"] as? String, "prior")
    }

    func testQwenOffPreservesExistingRootBudgetButReplacesEnvelope() {
        let c = context(level: .off, format: .qwenDual)
        var body: [String: Any] = ["thinking_budget": 99, "extra_body": ["old": true]]
        let trace = ThinkingRuleResolver.apply(to: &body, ctx: c)
        XCTAssertEqual(body["enable_thinking"] as? Bool, false)
        XCTAssertEqual(body["thinking_budget"] as? Int, 99)
        let extra = body["extra_body"] as? [String: Any]
        XCTAssertNil(extra?["old"])
        XCTAssertTrue(extra?["thinking_budget"] is NSNull)
        XCTAssertEqual(trace.emittedKeys, ["enable_thinking"])
    }

    func testQwenRootOnlyNeverChangesBudgetOrEnvelope() throws {
        var body: [String: Any] = ["thinking_budget": 99, "extra_body": ["old": true]]
        _ = ThinkingRuleResolver.apply(to: &body, ctx: context(level: .off, format: .qwenRootOnly))
        XCTAssertEqual(try json(body), #"{"enable_thinking":false,"extra_body":{"old":true},"thinking_budget":99}"#)
    }

    func testQwenBudgetsAtIntegerAndStrictInequalityBoundaries() {
        let cases = [(Int.min, 32768), (-1, 32768), (0, 32768), (1, 0), (2, 1),
                     (2048, 1), (2049, 1), (8192, 6144), (Int.max, 32768)]
        for (maxTokens, expected) in cases {
            var c = context(format: .qwenDual); c.maxTokens = maxTokens
            var body: [String: Any] = [:]
            _ = ThinkingRuleResolver.apply(to: &body, ctx: c)
            XCTAssertEqual(body["thinking_budget"] as? Int, expected > 0 ? expected : nil)
            let envelope = body["extra_body"] as? [String: Any]
            if expected == 0 { XCTAssertTrue(envelope?["thinking_budget"] is NSNull) }
            else { XCTAssertEqual(envelope?["thinking_budget"] as? Int, expected) }
        }
    }

    func testCustomPathRetainsSiblingsAndReplacesNonObjectParents() throws {
        var body: [String: Any] = ["root": ["keep": 7, "leaf": "scalar"], "untouched": false]
        let c = context(level: .off, format: .booleanToggle(path: ".root..leaf.enabled."))
        let trace = ThinkingRuleResolver.apply(to: &body, ctx: c)
        XCTAssertEqual(try json(body), #"{"root":{"keep":7,"leaf":{"enabled":false}},"untouched":false}"#)
        XCTAssertTrue(trace.emittedKeys.isEmpty)
    }

    func testCustomValueFallbackAndEmptyPathStillReportSelection() {
        var c = context(level: .max, format: .customPath(path: "...", values: [.high: "fallback"], offValue: "disabled"))
        var body: [String: Any] = [:]
        var trace = ThinkingRuleResolver.apply(to: &body, ctx: c)
        XCTAssertTrue(body.isEmpty)
        XCTAssertEqual(trace.clampedFrom, "fallback")
        XCTAssertEqual(trace.clampedTo, "fallback")
        c.level = .off
        trace = ThinkingRuleResolver.apply(to: &body, ctx: c)
        XCTAssertEqual(trace.clampedTo, "disabled")
        XCTAssertTrue(body.isEmpty)
    }

    func testCustomPathWithManyComponents() throws {
        let keys = (0..<512).map { "k\($0)" }
        let c = context(format: .extraBodyToggle(path: keys.joined(separator: ".")))
        var body: [String: Any] = ["sibling": 42]
        let trace = ThinkingRuleResolver.apply(to: &body, ctx: c)
        XCTAssertEqual(trace.emittedKeys, [keys[0]])
        XCTAssertEqual(body["sibling"] as? Int, 42)
        var cursor = body
        for key in keys.dropLast() { cursor = try XCTUnwrap(cursor[key] as? [String: Any]) }
        XCTAssertEqual(cursor[keys.last!] as? Bool, true)
    }

    func testIndependentOffGatesKeepTheirOrderEvenForOmitFormat() {
        var c = context("mimo-minimax", level: .off, format: .omitEverything)
        c.effortDeclarationIsAuthoritative = true; c.declaredEffortValues = ["HIGH"]
        var body: [String: Any] = [:]
        let trace = ThinkingRuleResolver.apply(to: &body, ctx: c)
        XCTAssertEqual(trace.gateEvents.map(\.logFragment), [
            "strict-effort-enum/modelFamily:suppressOffTier",
            "off-tier-not-declared/catalogAuthoritative:suppressOffTier"])
        XCTAssertTrue(body.isEmpty)
        XCTAssertTrue(trace.logLine.contains("gates=[strict-effort-enum/modelFamily:suppressOffTier off-tier-not-declared/catalogAuthoritative:suppressOffTier]"))
    }

    func testFamilyGatePrecedesEndpointAndCapabilityGates() {
        var c = context("minimax", format: .reasoningEffort(offValue: nil))
        c.supportsReasoning = false; c.isXAI = true; c.declaresNoEffortTiers = true
        var body: [String: Any] = [:]
        XCTAssertEqual(ThinkingRuleResolver.apply(to: &body, ctx: c).gateEvents.map(\.id), ["self-reasoning-family"])
        c.modelId = "grok"
        XCTAssertEqual(ThinkingRuleResolver.apply(to: &body, ctx: c).gateEvents.map(\.id), ["xai-no-effort-tiers"])
        c.usesUnifiedReasoningEffort = true
        XCTAssertEqual(ThinkingRuleResolver.apply(to: &body, ctx: c).gateEvents.map(\.id), ["non-reasoning-model"])
    }

    func testOffMembershipRemainsCaseSensitiveAfterAuthoritativeGate() {
        var c = context(level: .off)
        c.effortDeclarationIsAuthoritative = true; c.declaredEffortValues = ["NONE", "HIGH"]
        var body: [String: Any] = [:]
        let trace = ThinkingRuleResolver.apply(to: &body, ctx: c)
        XCTAssertTrue(body.isEmpty)
        XCTAssertEqual(trace.gateEvents.map(\.logFragment), ["off-tier-not-in-declared-set/catalogHeuristic:suppressOffTier"])
    }

    func testOpenAINativeDoesNotClampToCatalogAndRequiresReasoningCapability() {
        var c = context("gpt-5.6", level: .max); c.declaredEffortValues = ["low"]
        var body: [String: Any] = [:]
        let trace = ThinkingRuleResolver.apply(to: &body, ctx: c)
        XCTAssertEqual(body["reasoning_effort"] as? String, "max")
        XCTAssertEqual(trace.clampedFrom, "max"); XCTAssertEqual(trace.clampedTo, "max")
        c.supportsReasoning = nil; body = [:]
        XCTAssertTrue(ThinkingRuleResolver.apply(to: &body, ctx: c).gateEvents.isEmpty)
        XCTAssertTrue(body.isEmpty)
    }

    func testGeminiUnknownLiteAndSpecializedIdsRetainDifferentEnabledBehavior() {
        for id in ["unknown", "gemini-2.5-flash-lite"] {
            XCTAssertEqual(ThinkingRuleResolver.geminiThinkingConfig(modelId: id, level: .high)["thinkingBudget"] as? Int, 8192)
        }
        XCTAssertTrue(ThinkingRuleResolver.geminiThinkingConfig(modelId: "gemini-3.8-flash-image-preview", level: .max).isEmpty)
        XCTAssertTrue(ThinkingRuleResolver.geminiThinkingConfig(modelId: "gemini-2.5-flash-lite", level: .off).isEmpty)
    }
}
