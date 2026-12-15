import XCTest
@testable import Senko

final class ProactiveSourceTests: XCTestCase {
    func testProactiveSources() {
        XCTAssertTrue(SessionSource.isProactive("nudge"))
        XCTAssertTrue(SessionSource.isProactive("automation"))
        XCTAssertTrue(SessionSource.isProactive("scheduled"))
        for other in ["shortcut", "siri", "watch", "voice", "cli", "debug", ""] { XCTAssertFalse(SessionSource.isProactive(other)) }
        XCTAssertFalse(SessionSource.isProactive(nil))
    }

    @MainActor func testAutomationRunsUseAutomationSource() {
        let intent = AutomationRunner.intent(for: SenkoAutomation(name: "A", prompt: "P"), event: nil, source: "manual")
        XCTAssertEqual(intent.sessionSource, "automation")
        XCTAssertEqual(SendPromptIntent().sessionSource, "shortcut")
    }
}
