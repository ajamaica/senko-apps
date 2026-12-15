import XCTest

@testable import Senko

@MainActor
final class SessionBadgeFreshnessTests: XCTestCase {
    func testReconcileStampsOldInterruptionWithTailDateNotNow() {
        FrozenSessionBadgeContracts.verify("testReconcileStampsOldInterruptionWithTailDateNotNow")
    }

    func testReconcileKeepsRecentInterruptionFresh() {
        FrozenSessionBadgeContracts.verify("testReconcileKeepsRecentInterruptionFresh")
    }

    func testRepairRewritesPollutedStampToTailDate() {
        FrozenSessionBadgeContracts.verify("testRepairRewritesPollutedStampToTailDate")
    }

    func testRepairLeavesHonestStampsAlone() {
        FrozenSessionBadgeContracts.verify("testRepairLeavesHonestStampsAlone")
    }

    func testRepeatedReconcileDoesNotRefreshAnExistingStamp() {
        FrozenSessionBadgeContracts.verify("testRepeatedReconcileDoesNotRefreshAnExistingStamp")
    }

    func testPushFrontRestampSemantics() {
        FrozenSessionBadgeContracts.verify("testPushFrontRestampSemantics")
    }

    func testFrozenSessionBadgeContracts() {
        FrozenSessionBadgeContracts.verify(nil)
    }
}
