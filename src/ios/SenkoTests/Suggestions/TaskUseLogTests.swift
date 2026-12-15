import XCTest
@testable import Senko

final class TaskUseLogTests: XCTestCase {
    private func makeDefaults() -> UserDefaults {
        let name = "TaskUseLogTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: name) }
        return defaults
    }

    func testFactsMatchSharedTable() {
        XCTAssertEqual(SuggestionTaskFacts.access(for: "agenda"), .calendar)
        XCTAssertTrue(SuggestionTaskFacts.unattended("agenda"))
        XCTAssertEqual(SuggestionTaskFacts.access(for: "rewrite"), .none)
        XCTAssertFalse(SuggestionTaskFacts.unattended("rewrite"))
        XCTAssertEqual(SuggestionTaskFacts.access(for: "home"), .homeKit)
        XCTAssertFalse(SuggestionTaskFacts.unattended("home"))
        XCTAssertEqual(SuggestionTaskFacts.access(for: "custom-abc"), .none)
        XCTAssertTrue(SuggestionTaskFacts.unattended("custom-abc"))
        XCTAssertEqual(SuggestionTaskFacts.access(for: "no-such-task"), .none)
        XCTAssertFalse(SuggestionTaskFacts.unattended("no-such-task"))
        XCTAssertEqual(SuggestionTaskFacts.tryThisOrder,
                       ["agenda", "weather", "web", "research", "flappy", "translate", "rewrite"])
    }

    func testRecordThreeUsesReturnsThreeDates() {
        let log = TaskUseLog(defaults: makeDefaults())
        let now = Date()
        for offset in 0..<3 { log.record("agenda", at: now.addingTimeInterval(Double(offset))) }
        let uses = log.uses(since: now.addingTimeInterval(-60))
        XCTAssertEqual(uses["agenda"]?.count, 3)
        XCTAssertEqual(log.everUsed(), ["agenda"])
    }

    func testOldUseIsTrimmedButStaysEverUsed() {
        let log = TaskUseLog(defaults: makeDefaults())
        let now = Date()
        log.record("weather", at: now.addingTimeInterval(-15 * 86_400))
        log.record("agenda", at: now)
        XCTAssertNil(log.uses(since: now.addingTimeInterval(-30 * 86_400))["weather"])
        XCTAssertEqual(log.uses(since: now.addingTimeInterval(-30 * 86_400))["agenda"]?.count, 1)
        XCTAssertEqual(log.everUsed(), ["weather", "agenda"])
    }
}
