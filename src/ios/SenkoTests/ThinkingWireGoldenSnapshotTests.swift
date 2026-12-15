import XCTest

@testable import Senko

final class ThinkingWireGoldenSnapshotTests: XCTestCase {
    static let expectedSnapshot = FrozenThinkingContracts.snapshot(suite: "golden")

    func testGoldenSnapshotOfEveryBranch() {
        FrozenThinkingContracts.verify(
            suite: "golden", testClass: "ThinkingWireGoldenSnapshotTests",
            method: "testGoldenSnapshotOfEveryBranch", snapshot: Self.expectedSnapshot)
    }

    func testAuthoritativeFlagIsLoadBearingForOffTier() {
        FrozenThinkingContracts.verify(
            suite: "golden", testClass: "ThinkingWireGoldenSnapshotTests",
            method: "testAuthoritativeFlagIsLoadBearingForOffTier", snapshot: Self.expectedSnapshot)
    }

    func testPrintCurrentSnapshot() {
        FrozenThinkingContracts.verify(
            suite: "golden", testClass: "ThinkingWireGoldenSnapshotTests", method: "testPrintCurrentSnapshot",
            snapshot: Self.expectedSnapshot)
    }

    func testFrozenThinkingContracts() {
        FrozenThinkingContracts.verify(
            suite: "golden", testClass: "ThinkingWireGoldenSnapshotTests", method: nil,
            snapshot: Self.expectedSnapshot)
    }
}
