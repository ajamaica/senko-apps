import XCTest

@testable import Senko

final class ThinkingRulesRegressionTests: XCTestCase {
    func testMistralGateEmitsNoThinkingFields() {
        FrozenThinkingContracts.verify(
            suite: "regression", testClass: "ThinkingRulesRegressionTests",
            method: "testMistralGateEmitsNoThinkingFields")
    }

    func testMistralPredicateDrivesResponsesPathSuppression() {
        FrozenThinkingContracts.verify(
            suite: "regression", testClass: "ThinkingRulesRegressionTests",
            method: "testMistralPredicateDrivesResponsesPathSuppression")
    }

    func testVeniceNeverReceivesRootThinkingKey() {
        FrozenThinkingContracts.verify(
            suite: "regression", testClass: "ThinkingRulesRegressionTests",
            method: "testVeniceNeverReceivesRootThinkingKey")
    }

    func testUndeclaredGLMFamilySendsNoThinkingField() {
        FrozenThinkingContracts.verify(
            suite: "regression", testClass: "ThinkingRulesRegressionTests",
            method: "testUndeclaredGLMFamilySendsNoThinkingField")
    }

    func testDeclaredGLMModelReceivesRootReasoningEffort() {
        FrozenThinkingContracts.verify(
            suite: "regression", testClass: "ThinkingRulesRegressionTests",
            method: "testDeclaredGLMModelReceivesRootReasoningEffort")
    }

    func testSparseDeclaredSetClampsXhigh() {
        FrozenThinkingContracts.verify(
            suite: "regression", testClass: "ThinkingRulesRegressionTests",
            method: "testSparseDeclaredSetClampsXhigh")
    }

    func testUltraNeverReachesWireAsLiteral() {
        FrozenThinkingContracts.verify(
            suite: "regression", testClass: "ThinkingRulesRegressionTests",
            method: "testUltraNeverReachesWireAsLiteral")
    }

    func testMimoAndAgnesOmitEffortWhenOff() {
        FrozenThinkingContracts.verify(
            suite: "regression", testClass: "ThinkingRulesRegressionTests",
            method: "testMimoAndAgnesOmitEffortWhenOff")
    }

    func testUnknownVendorOmitsOffTierWhenNoneOffered() {
        FrozenThinkingContracts.verify(
            suite: "regression", testClass: "ThinkingRulesRegressionTests",
            method: "testUnknownVendorOmitsOffTierWhenNoneOffered")
    }

    func testAllowlistedOffTierIsSentExplicitly() {
        FrozenThinkingContracts.verify(
            suite: "regression", testClass: "ThinkingRulesRegressionTests",
            method: "testAllowlistedOffTierIsSentExplicitly")
    }

    func testDeepSeekV4SendsRootSiblings() {
        FrozenThinkingContracts.verify(
            suite: "regression", testClass: "ThinkingRulesRegressionTests",
            method: "testDeepSeekV4SendsRootSiblings")
    }

    func testDeepSeekV4ExplicitlyDisablesWhenOff() {
        FrozenThinkingContracts.verify(
            suite: "regression", testClass: "ThinkingRulesRegressionTests",
            method: "testDeepSeekV4ExplicitlyDisablesWhenOff")
    }

    func testArkHostedDeepSeekUsesUniformEffort() {
        FrozenThinkingContracts.verify(
            suite: "regression", testClass: "ThinkingRulesRegressionTests",
            method: "testArkHostedDeepSeekUsesUniformEffort")
    }

    func testQwenDualSendsAtRootAndExtraBody() {
        FrozenThinkingContracts.verify(
            suite: "regression", testClass: "ThinkingRulesRegressionTests",
            method: "testQwenDualSendsAtRootAndExtraBody")
    }

    func testQwenCompatibleEndpointOmitsDashScopeExtras() {
        FrozenThinkingContracts.verify(
            suite: "regression", testClass: "ThinkingRulesRegressionTests",
            method: "testQwenCompatibleEndpointOmitsDashScopeExtras")
    }

    func testOpenRouterUsesNestedReasoningAndOmitsWhenOff() {
        FrozenThinkingContracts.verify(
            suite: "regression", testClass: "ThinkingRulesRegressionTests",
            method: "testOpenRouterUsesNestedReasoningAndOmitsWhenOff")
    }

    func testQwenBudgetStaysStrictlyBelowMaxTokens() {
        FrozenThinkingContracts.verify(
            suite: "regression", testClass: "ThinkingRulesRegressionTests",
            method: "testQwenBudgetStaysStrictlyBelowMaxTokens")
    }

    func testQwenDropsBudgetWhenMaxTokensLeavesNoRoom() {
        FrozenThinkingContracts.verify(
            suite: "regression", testClass: "ThinkingRulesRegressionTests",
            method: "testQwenDropsBudgetWhenMaxTokensLeavesNoRoom")
    }

    func testAnthropicBudgetStaysBelowMaxTokens() {
        FrozenThinkingContracts.verify(
            suite: "regression", testClass: "ThinkingRulesRegressionTests",
            method: "testAnthropicBudgetStaysBelowMaxTokens")
    }

    func testClaudeOpusIdSeparatorNormalization() {
        FrozenThinkingContracts.verify(
            suite: "regression", testClass: "ThinkingRulesRegressionTests",
            method: "testClaudeOpusIdSeparatorNormalization")
    }

    func testBothMimoSpellingsResolveToSameCeiling() {
        FrozenThinkingContracts.verify(
            suite: "regression", testClass: "ThinkingRulesRegressionTests",
            method: "testBothMimoSpellingsResolveToSameCeiling")
    }

    func testNonReasoningFamilyMemberCapsAtOff() {
        FrozenThinkingContracts.verify(
            suite: "regression", testClass: "ThinkingRulesRegressionTests",
            method: "testNonReasoningFamilyMemberCapsAtOff")
    }

    func testSeedFamilyCapsAtHigh() {
        FrozenThinkingContracts.verify(
            suite: "regression", testClass: "ThinkingRulesRegressionTests", method: "testSeedFamilyCapsAtHigh"
        )
    }

    func testDeclaredTiersOverrideSubstringCeiling() {
        FrozenThinkingContracts.verify(
            suite: "regression", testClass: "ThinkingRulesRegressionTests",
            method: "testDeclaredTiersOverrideSubstringCeiling")
    }

    func testSparseDeclarationYieldsDistinctSelectableLevels() {
        FrozenThinkingContracts.verify(
            suite: "regression", testClass: "ThinkingRulesRegressionTests",
            method: "testSparseDeclarationYieldsDistinctSelectableLevels")
    }

    func testNonReasoningModelCapsAtOff() {
        FrozenThinkingContracts.verify(
            suite: "regression", testClass: "ThinkingRulesRegressionTests",
            method: "testNonReasoningModelCapsAtOff")
    }

    func testNonReasoningModelReceivesNoEffortField() {
        FrozenThinkingContracts.verify(
            suite: "regression", testClass: "ThinkingRulesRegressionTests",
            method: "testNonReasoningModelReceivesNoEffortField")
    }

    func testFrozenThinkingContracts() {
        FrozenThinkingContracts.verify(
            suite: "regression", testClass: "ThinkingRulesRegressionTests", method: nil)
    }
}
