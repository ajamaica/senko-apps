import XCTest

@testable import Senko

final class ThinkingRulePersistenceTests: XCTestCase {
    func testEmptyUserRulesChangesNothing() {
        FrozenThinkingContracts.verify(
            suite: "persistence", testClass: "ThinkingRulePersistenceTests",
            method: "testEmptyUserRulesChangesNothing")
    }

    func testUserRuleOverridesBuiltIn() {
        FrozenThinkingContracts.verify(
            suite: "persistence", testClass: "ThinkingRulePersistenceTests",
            method: "testUserRuleOverridesBuiltIn")
    }

    func testNonMatchingUserRuleIsInert() {
        FrozenThinkingContracts.verify(
            suite: "persistence", testClass: "ThinkingRulePersistenceTests",
            method: "testNonMatchingUserRuleIsInert")
    }

    func testFirstMatchingUserRuleWins() {
        FrozenThinkingContracts.verify(
            suite: "persistence", testClass: "ThinkingRulePersistenceTests",
            method: "testFirstMatchingUserRuleWins")
    }

    func testBuiltInFloorStillApplies() {
        FrozenThinkingContracts.verify(
            suite: "persistence", testClass: "ThinkingRulePersistenceTests",
            method: "testBuiltInFloorStillApplies")
    }

    func testWireFormatRoundTrip() {
        FrozenThinkingContracts.verify(
            suite: "persistence", testClass: "ThinkingRulePersistenceTests", method: "testWireFormatRoundTrip"
        )
    }

    func testUnknownFormatDecodesToNil() {
        FrozenThinkingContracts.verify(
            suite: "persistence", testClass: "ThinkingRulePersistenceTests",
            method: "testUnknownFormatDecodesToNil")
    }

    func testScopeRoundTripAndNormalisation() {
        FrozenThinkingContracts.verify(
            suite: "persistence", testClass: "ThinkingRulePersistenceTests",
            method: "testScopeRoundTripAndNormalisation")
    }

    func testCacheEmptyIsSafeDefault() {
        FrozenThinkingContracts.verify(
            suite: "persistence", testClass: "ThinkingRulePersistenceTests",
            method: "testCacheEmptyIsSafeDefault")
    }

    func testFrozenThinkingContracts() {
        FrozenThinkingContracts.verify(
            suite: "persistence", testClass: "ThinkingRulePersistenceTests", method: nil)
    }
}
