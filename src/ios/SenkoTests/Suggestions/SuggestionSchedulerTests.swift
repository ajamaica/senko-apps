import UserNotifications
import XCTest
@testable import Senko

@MainActor
final class SuggestionSchedulerTests: XCTestCase {
    private func makeDefaults() -> UserDefaults {
        let name = "SuggestionSchedulerTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: name) }
        return defaults
    }

    func testRequestCarriesPrefixCategoryUserInfoAndTrigger() throws {
        let fireAt = Calendar.current.date(from: DateComponents(year: 2030, month: 3, day: 6, hour: 20))!
        let suggestion = PlannedSuggestion(kind: .tomorrowBrief, fireAt: fireAt, eventCount: 3)
        let requests = SuggestionScheduler.requests(for: [suggestion])
        XCTAssertEqual(requests.count, 1)
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.identifier, "senko.suggestion.tomorrow-brief.\(Int(fireAt.timeIntervalSince1970))")
        XCTAssertEqual(request.content.categoryIdentifier, "SENKO_SUGGESTION")
        XCTAssertEqual(request.content.userInfo["suggestion"] as? String, "tomorrow-brief")
        XCTAssertEqual(request.content.userInfo["fireAt"] as? TimeInterval, fireAt.timeIntervalSince1970)
        let trigger = try XCTUnwrap(request.trigger as? UNCalendarNotificationTrigger)
        XCTAssertFalse(trigger.repeats)
        XCTAssertEqual(trigger.nextTriggerDate(), fireAt)
    }

    func testTaskSuggestionCarriesTaskId() throws {
        let fireAt = Date(timeIntervalSinceNow: 86_400)
        let request = try XCTUnwrap(SuggestionScheduler.requests(
            for: [PlannedSuggestion(kind: .tryThis, fireAt: fireAt, taskId: "weather")]).first)
        XCTAssertEqual(request.content.userInfo["taskId"] as? String, "weather")
    }

    func testUnknownTaskYieldsNoRequest() {
        let suggestion = PlannedSuggestion(kind: .makeRoutine, fireAt: Date(timeIntervalSinceNow: 3600), taskId: "no-such-task")
        XCTAssertTrue(SuggestionScheduler.requests(for: [suggestion]).isEmpty)
    }

    func testEnabledKindsEmptyWhenMasterOff() {
        let settings = SuggestionSettings(defaults: makeDefaults())
        XCTAssertFalse(settings.enabled)
        XCTAssertTrue(settings.enabledKinds.isEmpty)
    }

    func testEnabledKindsOmitsKindTurnedOff() {
        let settings = SuggestionSettings(defaults: makeDefaults())
        settings.enabled = true
        settings.set(.tryThis, on: false)
        XCTAssertEqual(settings.enabledKinds, [.tomorrowBrief, .makeRoutine, .pickUp])
        XCTAssertFalse(settings.isOn(.tryThis))
    }

    func testHistoryRoundTrips() {
        let settings = SuggestionSettings(defaults: makeDefaults())
        var history = SuggestionHistory()
        history.deliveries.append(.init(kind: .makeRoutine, fireAt: Date(timeIntervalSince1970: 1_800_000_000), key: "agenda"))
        history.misses["try-this"] = 1
        history.pausedUntil["pick-up"] = Date(timeIntervalSince1970: 1_800_100_000)
        settings.history = history
        XCTAssertEqual(settings.history, history)
    }

    private typealias Row = (isAssistant: Bool, text: String?)

    func testQuestionEndedOpen() {
        XCTAssertTrue(SuggestionChatRule.endedOpen(messages: [(false, "hi"), (true, "Shall I go on?")] as [Row]))
        XCTAssertTrue(SuggestionChatRule.endedOpen(messages: [(true, "Is it ready؟")] as [Row]))
    }

    func testToolOnlyAssistantRowAfterQuestionStillOpen() {
        XCTAssertTrue(SuggestionChatRule.endedOpen(messages: [(true, "Which one?"), (true, nil)] as [Row]))
    }

    func testUserReplyAfterQuestionIsNotOpen() {
        XCTAssertFalse(SuggestionChatRule.endedOpen(messages: [(true, "Which one?"), (false, "The first")] as [Row]))
    }

    func testStatementIsNotOpen() {
        XCTAssertFalse(SuggestionChatRule.endedOpen(messages: [(true, "Done.")] as [Row]))
    }

    func testFormattedQuestionEmojiFollowUpAndChoicesCardEndedOpen() {
        XCTAssertTrue(SuggestionChatRule.endedOpen(messages: [(true, "**Should I add this to your calendar?**")] as [Row]))
        XCTAssertTrue(SuggestionChatRule.endedOpen(messages: [(true, "Want me to go ahead? 😊")] as [Row]))
        XCTAssertTrue(SuggestionChatRule.endedOpen(messages: [(true, "Want me to draft that email? Just let me know.")] as [Row]))
        XCTAssertTrue(SuggestionChatRule.endedOpen(messages: [(true, "Should I add a reminder? (I can keep it brief.)")] as [Row]))
        XCTAssertTrue(SuggestionChatRule.endedOpen(messages: [(true, "Pick a flight:\n```choices\n{\"prompt\":\"Which?\",\"options\":[{\"label\":\"8:05 AM\"}]}\n```")] as [Row]))
        XCTAssertFalse(SuggestionChatRule.endedOpen(messages: [(true, "What is recursion? It is a function calling itself. It requires a base case to stop.")] as [Row]))
    }

    func testTryThisAnchorPersistsAndClearPauseResetsMisses() {
        let settings = SuggestionSettings(defaults: makeDefaults())
        let first = Date(timeIntervalSince1970: 1_800_000_000)
        let later = first.addingTimeInterval(3 * 86_400)
        XCTAssertEqual(settings.ensureTryThisAnchor(now: first), first)
        XCTAssertEqual(settings.ensureTryThisAnchor(now: later), first)

        var history = SuggestionHistory()
        history.misses["try-this"] = 1
        history.pausedUntil["try-this"] = later
        history.pausedUntil["pick-up"] = later
        settings.history = history

        settings.clearPause(for: .tryThis)
        XCTAssertNil(settings.history.misses["try-this"])
        XCTAssertNil(settings.history.pausedUntil["try-this"])
        XCTAssertEqual(settings.history.pausedUntil["pick-up"], later)

        settings.clearPause()
        XCTAssertNil(settings.history.pausedUntil["pick-up"])
    }

    func testNextPlannedReturnsEarliestFutureSuggestion() {
        let settings = SuggestionSettings(defaults: makeDefaults())
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let past = PlannedSuggestion(kind: .tryThis, fireAt: now.addingTimeInterval(-60), taskId: "web")
        let soon = PlannedSuggestion(kind: .pickUp, fireAt: now.addingTimeInterval(3600), sessionId: "c1")
        let later = PlannedSuggestion(kind: .tomorrowBrief, fireAt: now.addingTimeInterval(7200), eventCount: 2)
        settings.planned = [later, past, soon]
        XCTAssertEqual(settings.nextPlanned(after: now), soon)
    }
}
