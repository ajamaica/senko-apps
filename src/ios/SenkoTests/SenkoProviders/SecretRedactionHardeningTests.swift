import Foundation
import XCTest
@testable import Senko

/// Hostile input never makes the masking slow (it runs on the main actor for
/// the vision fallback), and the masking covers the shapes a first pass missed.
final class SecretRedactionHardeningTests: XCTestCase {
    /// Runs `work` off the test thread and fails if it takes longer than `seconds`.
    private func assertFinishes(within seconds: TimeInterval, _ label: String, _ work: @escaping @Sendable () -> Void,
                                file: StaticString = #filePath, line: UInt = #line) {
        let done = expectation(description: label)
        let started = Date()
        DispatchQueue.global(qos: .userInitiated).async { work(); done.fulfill() }
        let result = XCTWaiter().wait(for: [done], timeout: seconds)
        XCTAssertEqual(result, .completed, "\(label) took more than \(seconds) s", file: file, line: line)
        if result == .completed { XCTAssertLessThan(Date().timeIntervalSince(started), seconds, label, file: file, line: line) }
    }

    private static let megabyte = 1 << 20

    private static let hostile: [(String, String)] = [
        ("letters without a scheme", String(repeating: "a", count: megabyte)),
        ("scheme-like words", String(repeating: "ab:", count: megabyte / 3)),
        ("escaped quotes, never closed", String(repeating: "\\\"", count: megabyte / 2)),
        ("quotes and colons", String(repeating: "\"a\":", count: megabyte / 4)),
        ("open brackets under a secret name", "{\"api_key\":" + String(repeating: "[", count: megabyte)),
        ("pairs", String(repeating: "token=", count: megabyte / 6)),
        ("addresses", String(repeating: "https://h.example/?k=v ", count: megabyte / 23)),
        ("escaped addresses", String(repeating: "https:\\/\\/h.example\\/?sig=v ", count: megabyte / 28)),
        ("key prefixes", String(repeating: "sk-", count: megabyte / 3)),
        ("bearer words", String(repeating: "Bearer ", count: megabyte / 7)),
    ]

    func testErrorTextIsFastOnHostileInput() {
        for (label, text) in Self.hostile {
            assertFinishes(within: 3, label) { _ = SecretRedaction.errorText(text, cap: 300) }
        }
    }

    /// Every pass on its own, with no window: each must be linear.
    func testEveryPassIsLinearOnAMegabyte() {
        for (label, text) in Self.hostile {
            assertFinishes(within: 6, "inText: \(label)") { _ = SecretRedaction.inText(text) }
            assertFinishes(within: 6, "unwindowed: \(label)") { _ = SecretRedaction.errorText(text, cap: Self.megabyte * 4) }
        }
    }

    func testTheWindowNeverShowsPartOfACutSecret() {
        let text = String(repeating: "word ", count: 2_000) + "sk-" + String(repeating: "Z", count: 20_000)
        let shown = SecretRedaction.errorText(text, cap: 100_000)
        XCTAssertFalse(shown.contains("ZZZZ"), "a key cut by the window is dropped, not shown in part")
        XCTAssertLessThanOrEqual(SecretRedaction.errorText(String(repeating: "x", count: 50_000), cap: 300).count, 300)
    }
}
