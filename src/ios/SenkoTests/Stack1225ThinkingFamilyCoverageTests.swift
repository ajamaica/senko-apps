import XCTest

@testable import Senko

/// Hand-written checks for the model families that have no row in the frozen
/// thinking corpus: MiniMax, Kimi/Moonshot, gpt-4*, gpt-5.6 sol/terra/luna,
/// bytedance-seed and Gemini 2.5 Flash-Lite. Every expectation is a literal;
/// nothing is read from a fixture and nothing depends on the device language.
final class Stack1225ThinkingFamilyCoverageTests: XCTestCase {
    private let ladder: [ThinkingLevel] = [.off, .low, .medium, .high, .xhigh, .max, .ultra]

    private func model(
        _ id: String, supportsReasoning: Bool? = true, tiers: [String]? = nil, authoritative: Bool? = nil
    ) -> LLMModel {
        var value = LLMModel(
            id: id, displayName: id, provider: "Stack1225", supportsReasoning: supportsReasoning,
            reasoningEffortValues: tiers)
        value.effortDeclarationIsAuthoritative = authoritative
        return value
    }

    /// The request body the OpenAI-compatible path would send, starting from an empty body.
    private func wire(
        _ model: LLMModel, _ level: ThinkingLevel, offEffort: String? = "none", unified: Bool = false
    ) -> [String: Any] {
        var body: [String: Any] = [:]
        OpenAIAgentProvider.injectThinkingParams(
            into: &body, model: model, level: level, isOpenRouter: false, maxTokens: 8192,
            offEffort: offEffort, unifiedReasoningEffort: unified)
        return body
    }

    private func context(_ model: LLMModel, _ level: ThinkingLevel, offEffort: String? = "none")
        -> ThinkingResolveContext
    {
        ThinkingResolveContext(
            modelId: model.id, supportsReasoning: model.supportsReasoning,
            declaredEffortValues: model.reasoningEffortValues,
            effortDeclarationIsAuthoritative: model.effortDeclarationIsAuthoritative ?? false,
            level: level, maxTokens: 8192, isOpenRouter: false, usesUnifiedReasoningEffort: false,
            isMistral: false, offEffort: offEffort)
    }

    private func assertBody(
        _ actual: [String: Any], _ expected: [String: Any], _ what: String,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(actual as NSDictionary, expected as NSDictionary, what, file: file, line: line)
    }

    /// Asserts the `reasoning_effort` sent at each of the seven levels; nil means an empty body.
    private func assertEfforts(
        _ model: LLMModel, _ expected: [String?], offEffort: String? = "none",
        file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(expected.count, ladder.count, file: file, line: line)
        for (level, effort) in zip(ladder, expected) {
            let want: [String: Any] = effort.map { ["reasoning_effort": $0] } ?? [:]
            assertBody(
                wire(model, level, offEffort: offEffort), want, "\(model.id) at \(level.rawValue)",
                file: file, line: line)
        }
    }

    // MARK: - MiniMax

    func testMiniMaxWithOnTiersOnlyNeverSendsAnUndeclaredOffValue() {
        let m3 = model("minimax-m3", tiers: ["low", "medium", "high"])
        assertEfforts(m3, [nil, "low", "medium", "high", "high", "high", "high"])

        var body: [String: Any] = [:]
        let trace = ThinkingRuleResolver.apply(to: &body, ctx: context(m3, .off))
        XCTAssertTrue(body.isEmpty)
        XCTAssertEqual(trace.matchedRuleLabel, "openai-compatible-default")
        XCTAssertEqual(
            trace.gateEvents.map(\.logFragment),
            ["off-tier-not-in-declared-set/catalogHeuristic:suppressOffTier"])
    }

    func testMiniMaxThatDeclaresAnOffTierStillSendsIt() {
        let m25 = model("minimax-m2.5", tiers: ["none", "minimal", "low", "medium", "high"])
        assertEfforts(m25, ["none", "low", "medium", "high", "high", "high", "high"])
    }

    func testAuthoritativeDeclarationDecidesWhetherMiniMaxOffReachesTheWire() {
        // "low" is a declared tier, so only the authoritative flag separates the two bodies.
        let tiers = ["low", "medium", "high"]
        let trusted = wire(model("minimax-m3", tiers: tiers, authoritative: true), .off, offEffort: "low")
        let guessed = wire(model("minimax-m3", tiers: tiers, authoritative: false), .off, offEffort: "low")
        assertBody(trusted, [:], "an authoritative catalog with no off tier withholds the off value")
        assertBody(guessed, ["reasoning_effort": "low"], "a non-authoritative guess keeps the user's off value")

        var body: [String: Any] = [:]
        let trace = ThinkingRuleResolver.apply(
            to: &body, ctx: context(model("minimax-m3", tiers: tiers, authoritative: true), .off, offEffort: "low"))
        XCTAssertEqual(
            trace.gateEvents.map(\.logFragment), ["off-tier-not-declared/catalogAuthoritative:suppressOffTier"])
    }

    // MARK: - Kimi / Moonshot

    func testKimiSparseDeclarationClampsDownToTheNearestDeclaredTier() {
        let kimi = model("moonshotai/Kimi-K3", tiers: ["none", "low", "high", "max"])
        assertEfforts(kimi, ["none", "low", "low", "high", "high", "max", "max"])
    }

    // MARK: - Families that reason on their own when nothing is declared

    func testUndeclaredMiniMaxAndKimiSendNoThinkingField() {
        for id in ["minimax-m3", "MiniMax-M2.5", "moonshotai/Kimi-K3", "kimi-k2"] {
            let undeclared = model(id)
            assertEfforts(undeclared, [nil, nil, nil, nil, nil, nil, nil])
            for level in [ThinkingLevel.off, .high] {
                var body: [String: Any] = [:]
                let trace = ThinkingRuleResolver.apply(to: &body, ctx: context(undeclared, level))
                XCTAssertTrue(body.isEmpty, "\(id) at \(level.rawValue)")
                XCTAssertEqual(
                    trace.gateEvents.map(\.logFragment), ["self-reasoning-family/modelFamily:emitNothing"],
                    "\(id) at \(level.rawValue)")
            }
            // A unified gateway takes the effort field even when the id is in the family list.
            assertBody(
                wire(undeclared, .high, unified: true), ["reasoning_effort": "high"], "\(id) on a unified gateway")
        }
    }

    // MARK: - gpt-4*

    func testGPT4ModelsWithoutReasoningReceiveNoEffortAtAnyLevel() {
        let gpt4o = model("gpt-4o", supportsReasoning: false)
        assertEfforts(gpt4o, [nil, nil, nil, nil, nil, nil, nil])
        XCTAssertEqual(gpt4o.catalogMaxThinkingLevel, .off)

        let mini = model("gpt-4o-mini", supportsReasoning: false)
        XCTAssertNil(wire(mini, .high, offEffort: nil)["reasoning_effort"])
        assertBody(wire(mini, .high, offEffort: nil), [:], "gpt-4o-mini at high")

        for level in [ThinkingLevel.off, .high] {
            var body: [String: Any] = [:]
            let trace = ThinkingRuleResolver.apply(to: &body, ctx: context(gpt4o, level))
            XCTAssertTrue(body.isEmpty)
            XCTAssertEqual(trace.matchedRuleLabel, "openai-native", "gpt-4* must match the native OpenAI rule")
            XCTAssertTrue(trace.emittedKeys.isEmpty)
        }
    }

    // MARK: - gpt-5.6 sol / terra / luna

    func testGPT56UltraIsSentAsMaxAndNeverAsTheLiteralUltra() {
        for id in ["gpt-5.6-sol", "gpt-5.6-terra", "gpt-5.6-luna"] {
            let declared = model(id, tiers: ["low", "medium", "high", "xhigh", "max"])
            let body = wire(declared, .ultra, offEffort: nil)
            XCTAssertNotEqual(body["reasoning_effort"] as? String, "ultra", id)
            assertBody(body, ["reasoning_effort": "max"], "\(id) at ultra")
            assertBody(wire(declared, .max, offEffort: nil), ["reasoning_effort": "max"], "\(id) at max")
            assertBody(wire(declared, .xhigh, offEffort: nil), ["reasoning_effort": "xhigh"], "\(id) at xhigh")

            XCTAssertEqual(ThinkingLevelCatalog.declaredMaxLevel(for: id), .max, id)
            XCTAssertEqual(declared.catalogMaxThinkingLevel, .max, id)
            XCTAssertEqual(model(id).catalogMaxThinkingLevel, .max, "\(id) with no declared tiers")
        }
    }

    // MARK: - bytedance-seed

    func testByteDanceSeedCapsAtHigh() {
        for id in ["seed-1.6", "bytedance-seed/seed-2.0", "bytedance-seed-2.0-pro"] {
            XCTAssertEqual(ThinkingLevelCatalog.declaredMaxLevel(for: id), .high, id)
            XCTAssertEqual(model(id).catalogMaxThinkingLevel, .high, id)
        }
        XCTAssertEqual(model("bytedance-seed/seed-2.0", supportsReasoning: false).catalogMaxThinkingLevel, .off)
    }

    // MARK: - Gemini 2.5 Flash-Lite

    func testGemini25FlashLiteOmitsConfigWhenOffAndUsesTheFlashBudgetsWhenOn() {
        let id = "gemini-2.5-flash-lite"
        let budgets: [(ThinkingLevel, Int)] = [
            (.low, 1024), (.medium, 4096), (.high, 8192), (.xhigh, 16384), (.max, 16384), (.ultra, 16384),
        ]
        let builders: [(String, ThinkingLevel) -> [String: Any]] = [
            { ThinkingRuleResolver.geminiThinkingConfig(modelId: $0, level: $1) },
            { ThinkingNativePolicy.gemini(modelId: $0, level: $1) },
        ]
        for build in builders {
            assertBody(build(id, .off), [:], "flash-lite off sends no thinking config")
            for (level, budget) in budgets {
                assertBody(
                    build(id, level), ["includeThoughts": true, "thinkingBudget": budget],
                    "flash-lite at \(level.rawValue)")
            }
        }
        // Plain 2.5 Flash is the control: off there is an explicit zero budget, not an omission.
        assertBody(
            ThinkingNativePolicy.gemini(modelId: "gemini-2.5-flash", level: .off), ["thinkingBudget": 0],
            "flash off")
    }
}
