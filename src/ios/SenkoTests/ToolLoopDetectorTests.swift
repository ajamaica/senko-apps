import XCTest

@testable import Senko

final class ToolLoopDetectorTests: XCTestCase {
    func testNestedFingerprintHasKnownDigestAndIgnoresOnlyTopLevelTitle() {
        FrozenLoopContracts.verify("testNestedFingerprintHasKnownDigestAndIgnoresOnlyTopLevelTitle")
    }

    func testFingerprintFallbackAndInvalidNumberPolicy() {
        FrozenLoopContracts.verify("testFingerprintFallbackAndInvalidNumberPolicy")
    }

    func testOutcomeNormalizesNoiseAndGivesErrorPrecedence() {
        FrozenLoopContracts.verify("testOutcomeNormalizesNoiseAndGivesErrorPrecedence")
    }

    func testMissingToolMatchingPreservesPatternPriorityAndUnicodeRanges() {
        FrozenLoopContracts.verify("testMissingToolMatchingPreservesPatternPriorityAndUnicodeRanges")
    }

    func testPostResultNeverBlocksAndSharedWarningBucketIsConsumedOnce() {
        FrozenLoopContracts.verify("testPostResultNeverBlocksAndSharedWarningBucketIsConsumedOnce")
    }

    func testUnrelatedCallsDoNotResetProgressButChangedResultsDo() {
        FrozenLoopContracts.verify("testUnrelatedCallsDoNotResetProgressButChangedResultsDo")
    }

    func testUnknownToolsCountTheProposedAttemptAndRequireMatchingCalledTool() {
        FrozenLoopContracts.verify("testUnknownToolsCountTheProposedAttemptAndRequireMatchingCalledTool")
    }

    func testEvictionDropsRepeatedCallsAndUppercasePollRetainsIOSPolicy() {
        FrozenLoopContracts.verify("testEvictionDropsRepeatedCallsAndUppercasePollRetainsIOSPolicy")
    }

    func testGenericRepeat_emitsWarningAtThreshold() {
        FrozenLoopContracts.verify("testGenericRepeat_emitsWarningAtThreshold")
    }

    func testGenericRepeat_differentArgsDoNotAccumulate() {
        FrozenLoopContracts.verify("testGenericRepeat_differentArgsDoNotAccumulate")
    }

    func testUnknownToolRepeat_blocksAtTenConsecutive() {
        FrozenLoopContracts.verify("testUnknownToolRepeat_blocksAtTenConsecutive")
    }

    func testUnknownToolRepeat_recoveryOnDifferentToolDoesNotBlock() {
        FrozenLoopContracts.verify("testUnknownToolRepeat_recoveryOnDifferentToolDoesNotBlock")
    }

    func testPollNoProgress_warningAtTenCriticalAtTwenty() {
        FrozenLoopContracts.verify("testPollNoProgress_warningAtTenCriticalAtTwenty")
    }

    func testPollNoProgress_resetsWhenResultChanges() {
        FrozenLoopContracts.verify("testPollNoProgress_resetsWhenResultChanges")
    }

    func testGlobalCircuitBreaker_blocksAtThirty() {
        FrozenLoopContracts.verify("testGlobalCircuitBreaker_blocksAtThirty")
    }

    func testReset_clearsState() {
        FrozenLoopContracts.verify("testReset_clearsState")
    }

    func testArgsHash_ignoresToolTitle() {
        FrozenLoopContracts.verify("testArgsHash_ignoresToolTitle")
    }

    func testArgsHash_keyOrderInvariant() {
        FrozenLoopContracts.verify("testArgsHash_keyOrderInvariant")
    }

    func testFrozenLoopContracts() {
        FrozenLoopContracts.verify(nil)
    }
}
