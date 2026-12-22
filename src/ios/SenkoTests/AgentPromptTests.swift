import XCTest
@testable import Senko

final class AgentPromptTests: XCTestCase {
    private let clock = AgentPrompt.Clock(hour: "2026-10-19 14:00", zone: "America/Mexico_City", languages: ["en-US", "es-MX"])

    func testSectionsInOrderAfterTheIdentity() {
        let prompt = AgentPrompt.base(identity: "IDENTITY\n", modelCount: 3)
        XCTAssertTrue(prompt.hasPrefix("IDENTITY\nReference content:"))
        let headings = ["Available tools:", "Shared directory /var/senko/", "File creation guidelines:", "Tool call style:", "Accuracy and finishing:", "Tone and style:",
                        "Native Apple framework tools:", "You have 3 model(s) available.", "Environment variables:",
                        "Memory system:", "Scheduled tasks:"]
        var last = prompt.startIndex
        for heading in headings {
            guard let range = prompt.range(of: heading, range: last..<prompt.endIndex) else { return XCTFail("missing or out of order: \(heading)") }
            last = range.upperBound
        }
        XCTAssertTrue(prompt.hasSuffix("as the shell_execute notes above say.)"))
    }

    /// Later sections say how to edit GLOBAL.md, so nothing may call it read-only.
    func testGlobalMemoryIsNeverCalledReadOnly() {
        let prompt = AgentPrompt.base(identity: "", modelCount: 1)
        XCTAssertTrue(prompt.contains("Persistent global memory (edit it only when the user explicitly asks)."))
        XCTAssertFalse(prompt.contains("read-only, user-maintained"))
    }

    /// The time changes every hour. Anything after a change is read again by
    /// a provider that caches by prefix, so the fixed text must not hold it.
    func testTheFixedTextHasNoClockAndTheClockClosesThePrompt() {
        XCTAssertFalse(AgentPrompt.base(identity: "", modelCount: 1).contains("local time"))
        XCTAssertEqual(AgentPrompt.runtime(clock),
                       "\n\nApproximate local time: 2026-10-19 14:00 (America/Mexico_City). Device languages: en-US, es-MX.")
    }

    func testAWarmPartKeepsItsTextWhileTheChatIsBusy() {
        var part = AgentPrompt.WarmPart()
        let start = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(part.value(now: start) { "one" }, "one")
        // Each use within the quiet time keeps the text and restarts the wait.
        XCTAssertEqual(part.value(now: start.addingTimeInterval(200)) { "two" }, "one")
        XCTAssertEqual(part.value(now: start.addingTimeInterval(450)) { "two" }, "one")
        // Quiet for the full time: built again.
        XCTAssertEqual(part.value(now: start.addingTimeInterval(450 + AgentPrompt.WarmPart.quiet)) { "two" }, "two")
        // A clock that went backwards builds again.
        XCTAssertEqual(part.value(now: start) { "three" }, "three")
        // No text is kept like any other.
        var empty = AgentPrompt.WarmPart()
        XCTAssertNil(empty.value(now: start) { nil })
        XCTAssertNil(empty.value(now: start.addingTimeInterval(10)) { "late" })
    }

    func testMemoryStatus() {
        XCTAssertTrue(AgentPrompt.memoryStatus(enabled: true).hasPrefix("\n\nMemory status: ENABLED for this session."))
        let off = AgentPrompt.memoryStatus(enabled: false)
        XCTAssertTrue(off.hasPrefix("\n\nMemory status: DISABLED for this session. "))
        XCTAssertTrue(off.contains("/memory slash command"))
        XCTAssertTrue(off.hasSuffix("still applies above."))
    }

    func testHourIsRoundedDown() {
        let date = Date(timeIntervalSince1970: 1_760_900_000) // 2025-10-19 18:53:20 UTC
        XCTAssertEqual(AgentPrompt.hour(of: date, in: TimeZone(identifier: "UTC")!), "2025-10-19 18:00")
    }
}
