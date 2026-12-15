import XCTest

@testable import Senko

final class ThinkingWireGeminiAnthropicSnapshotTests: XCTestCase {
    static let expected = FrozenThinkingContracts.snapshot(suite: "native")

    func testGeminiAndAnthropicGoldenSnapshot() {
        FrozenThinkingContracts.verify(
            suite: "native", testClass: "ThinkingWireGeminiAnthropicSnapshotTests",
            method: "testGeminiAndAnthropicGoldenSnapshot", snapshot: Self.expected)
    }

    func testGemini37FlashOffFloorsToLowInsteadOfMinimal() {
        FrozenThinkingContracts.verify(
            suite: "native", testClass: "ThinkingWireGeminiAnthropicSnapshotTests",
            method: "testGemini37FlashOffFloorsToLowInsteadOfMinimal", snapshot: Self.expected)
    }

    func testPre37FlashOffKeepsMinimal() {
        FrozenThinkingContracts.verify(
            suite: "native", testClass: "ThinkingWireGeminiAnthropicSnapshotTests",
            method: "testPre37FlashOffKeepsMinimal", snapshot: Self.expected)
    }

    func testGemini37ProOffUnchangedAtLow() {
        FrozenThinkingContracts.verify(
            suite: "native", testClass: "ThinkingWireGeminiAnthropicSnapshotTests",
            method: "testGemini37ProOffUnchangedAtLow", snapshot: Self.expected)
    }

    func testGemini37FlashEnabledLevelsUnaffected() {
        FrozenThinkingContracts.verify(
            suite: "native", testClass: "ThinkingWireGeminiAnthropicSnapshotTests",
            method: "testGemini37FlashEnabledLevelsUnaffected", snapshot: Self.expected)
    }

    func testGemini37FlashSpecializedSuffixStillSendsNothing() {
        FrozenThinkingContracts.verify(
            suite: "native", testClass: "ThinkingWireGeminiAnthropicSnapshotTests",
            method: "testGemini37FlashSpecializedSuffixStillSendsNothing", snapshot: Self.expected)
    }

    func testFrozenThinkingContracts() {
        FrozenThinkingContracts.verify(
            suite: "native", testClass: "ThinkingWireGeminiAnthropicSnapshotTests", method: nil,
            snapshot: Self.expected)
    }
}
