import XCTest

@testable import Senko

@MainActor
final class ShareBufferTargetingTests: XCTestCase {
    func testUnstampedBufferIsAcceptedByAnySession() {
        FrozenShareBufferContracts.verify("testUnstampedBufferIsAcceptedByAnySession")
    }

    func testStampedBufferIsRefusedByOtherSessions() {
        FrozenShareBufferContracts.verify("testStampedBufferIsRefusedByOtherSessions")
    }

    func testDraftMatchesByEitherIdentity() {
        FrozenShareBufferContracts.verify("testDraftMatchesByEitherIdentity")
    }

    func testMergePreservesTheExistingTarget() {
        FrozenShareBufferContracts.verify("testMergePreservesTheExistingTarget")
    }

    func testMergeStillDeduplicatesIdenticalItems() {
        FrozenShareBufferContracts.verify("testMergeStillDeduplicatesIdenticalItems")
    }

    func testSetTargetWithoutBufferIsANoOp() {
        FrozenShareBufferContracts.verify("testSetTargetWithoutBufferIsANoOp")
    }

    func testFrozenShareBufferContracts() {
        FrozenShareBufferContracts.verify(nil)
    }
}
