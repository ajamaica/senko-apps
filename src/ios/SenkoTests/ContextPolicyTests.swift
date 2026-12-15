import XCTest

@testable import Senko

final class ContextPolicyTests: XCTestCase {
    func testServerContextRejectionDoesNotTriggerFallbackOrBlindRetry() {
        FrozenContextPolicyContracts.verify("testServerContextRejectionDoesNotTriggerFallbackOrBlindRetry")
    }

    func testRequestOverheadCountsPromptAndToolSchemas() {
        FrozenContextPolicyContracts.verify("testRequestOverheadCountsPromptAndToolSchemas")
    }

    @MainActor
    func testEstimateIncludesRequestOverhead() {
        FrozenContextPolicyContracts.verify("testEstimateIncludesRequestOverhead")
    }

    func testSummaryOutputBudgetStaysWithinTheModelCapAndTheWindow() {
        FrozenContextPolicyContracts.verify("testSummaryOutputBudgetStaysWithinTheModelCapAndTheWindow")
    }

    func testSegmentRetryOnlyForFailuresASmallerRequestCanFix() {
        FrozenContextPolicyContracts.verify("testSegmentRetryOnlyForFailuresASmallerRequestCanFix")
    }

    func testTier_below32K() {
        FrozenContextPolicyContracts.verify("testTier_below32K")
    }

    func testTier_exactly32K() {
        FrozenContextPolicyContracts.verify("testTier_exactly32K")
    }

    func testTier_48K() {
        FrozenContextPolicyContracts.verify("testTier_48K")
    }

    func testTier_exactly64K() {
        FrozenContextPolicyContracts.verify("testTier_exactly64K")
    }

    func testTier_100K() {
        FrozenContextPolicyContracts.verify("testTier_100K")
    }

    func testTier_exactly128K() {
        FrozenContextPolicyContracts.verify("testTier_exactly128K")
    }

    func testTier_200K() {
        FrozenContextPolicyContracts.verify("testTier_200K")
    }

    func testTier_1M() {
        FrozenContextPolicyContracts.verify("testTier_1M")
    }

    func testCompactThresholdLeavesOutputRoom() {
        FrozenContextPolicyContracts.verify("testCompactThresholdLeavesOutputRoom")
    }

    func testBoundary_31999() {
        FrozenContextPolicyContracts.verify("testBoundary_31999")
    }

    func testBoundary_63999() {
        FrozenContextPolicyContracts.verify("testBoundary_63999")
    }

    func testBoundary_127999() {
        FrozenContextPolicyContracts.verify("testBoundary_127999")
    }

    func testCheck_ok_128Kplus() {
        FrozenContextPolicyContracts.verify("testCheck_ok_128Kplus")
    }

    func testCheck_needsCompact_128Kplus() {
        FrozenContextPolicyContracts.verify("testCheck_needsCompact_128Kplus")
    }

    func testCheck_justBelowCompact_128Kplus() {
        FrozenContextPolicyContracts.verify("testCheck_justBelowCompact_128Kplus")
    }

    func testCheck_needsCompact_below32K() {
        FrozenContextPolicyContracts.verify("testCheck_needsCompact_below32K")
    }

    func testCheck_ok_below32K() {
        FrozenContextPolicyContracts.verify("testCheck_ok_below32K")
    }

    func testCheck_needsCompact_32_64K() {
        FrozenContextPolicyContracts.verify("testCheck_needsCompact_32_64K")
    }

    func testCheck_ok_32_64K() {
        FrozenContextPolicyContracts.verify("testCheck_ok_32_64K")
    }

    func testCheck_64_128K_offloadZoneDoesNotTriggerCompact() {
        FrozenContextPolicyContracts.verify("testCheck_64_128K_offloadZoneDoesNotTriggerCompact")
    }

    func testEveryWindowCompacts() {
        FrozenContextPolicyContracts.verify("testEveryWindowCompacts")
    }

    func testSmallWindowBudgetsLeaveRoomAfterCompaction() {
        FrozenContextPolicyContracts.verify("testSmallWindowBudgetsLeaveRoomAfterCompaction")
    }

    func testToolResultLimitFollowsSmallWindows() {
        FrozenContextPolicyContracts.verify("testToolResultLimitFollowsSmallWindows")
    }

    func testShouldOffload_triggers_below32K() {
        FrozenContextPolicyContracts.verify("testShouldOffload_triggers_below32K")
    }

    func testShouldOffload_triggers_32_64K() {
        FrozenContextPolicyContracts.verify("testShouldOffload_triggers_32_64K")
    }

    func testShouldOffload_triggers_128Kplus() {
        FrozenContextPolicyContracts.verify("testShouldOffload_triggers_128Kplus")
    }

    func testOffloadHysteresis_32_64K() {
        FrozenContextPolicyContracts.verify("testOffloadHysteresis_32_64K")
    }

    func testOffloadHysteresis_64_128K() {
        FrozenContextPolicyContracts.verify("testOffloadHysteresis_64_128K")
    }

    func testOffloadHysteresis_128Kplus() {
        FrozenContextPolicyContracts.verify("testOffloadHysteresis_128Kplus")
    }

    func testCompactNotRetriggered_whenSummaryBelowThreshold() {
        FrozenContextPolicyContracts.verify("testCompactNotRetriggered_whenSummaryBelowThreshold")
    }

    func testCompactNotRetriggered_evenLargeSummary() {
        FrozenContextPolicyContracts.verify("testCompactNotRetriggered_evenLargeSummary")
    }

    func testRepeatedOffload_doesNotOscillate() {
        FrozenContextPolicyContracts.verify("testRepeatedOffload_doesNotOscillate")
    }

    func testRepeatedCompact_doesNotOscillate() {
        FrozenContextPolicyContracts.verify("testRepeatedCompact_doesNotOscillate")
    }

    func testEndToEnd_128K_belowAllThresholds() {
        FrozenContextPolicyContracts.verify("testEndToEnd_128K_belowAllThresholds")
    }

    func testEndToEnd_128K_triggersOffloadNotCompact() {
        FrozenContextPolicyContracts.verify("testEndToEnd_128K_triggersOffloadNotCompact")
    }

    func testEndToEnd_128K_triggersCompact() {
        FrozenContextPolicyContracts.verify("testEndToEnd_128K_triggersCompact")
    }

    func testEndToEnd_16K_triggersCompact() {
        FrozenContextPolicyContracts.verify("testEndToEnd_16K_triggersCompact")
    }

    func testEndToEnd_48K_triggersCompact() {
        FrozenContextPolicyContracts.verify("testEndToEnd_48K_triggersCompact")
    }

    func testZeroContextWindow() {
        FrozenContextPolicyContracts.verify("testZeroContextWindow")
    }

    func testVerySmallWindow_8K() {
        FrozenContextPolicyContracts.verify("testVerySmallWindow_8K")
    }

    func testFrozenContextPolicyContracts() {
        FrozenContextPolicyContracts.verify(nil)
    }
}
