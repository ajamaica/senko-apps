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
            for: [PlannedSuggestion(kind: .makeRoutine, fireAt: fireAt, taskId: "weather")]).first)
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
        settings.set(.followUp, on: false)
        XCTAssertEqual(settings.enabledKinds, [.tomorrowBrief, .makeRoutine])
        XCTAssertFalse(settings.isOn(.followUp))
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

    /// A retired kind in stored history still reads, so routines offered before are not offered again.
    func testHistoryFromBeforeFollowUpsStillReads() throws {
        let old = Data(#"{"deliveries":[{"kind":"try-this","fireAt":0,"tapped":false,"settled":true},{"kind":"make-routine","fireAt":0,"key":"agenda","tapped":false,"settled":true}],"misses":{},"pausedUntil":{}}"#.utf8)
        let history = try JSONDecoder().decode(SuggestionHistory.self, from: old)
        XCTAssertEqual(history.deliveries.map(\.kind), [.tryThis, .makeRoutine])
        XCTAssertNil(history.declinedTopics)
    }

    func testClearPauseAndDecline() {
        let settings = SuggestionSettings(defaults: makeDefaults())
        var history = SuggestionHistory()
        history.misses["follow-up"] = 1
        history.pausedUntil["make-routine"] = Date(timeIntervalSince1970: 1_800_000_000)
        settings.history = history
        settings.decline(topic: "trip")
        settings.clearPause(for: .followUp)
        XCTAssertNil(settings.history.misses["follow-up"])
        XCTAssertNotNil(settings.history.pausedUntil["make-routine"])
        settings.clearPause()
        XCTAssertTrue(settings.history.pausedUntil.isEmpty)
        XCTAssertEqual(settings.history.declinedTopics, ["trip"])
    }

    func testFollowUpRequestCarriesItsWordsTopicAndPrompt() throws {
        let item = SuggestionFollowUp(topic: "trip", fireAt: Date(timeIntervalSinceNow: 86_400), text: "Your trip is Friday. Want a packing list?",
                                      prompt: "Make a packing list", note: "n", noteFile: "f", sessionId: "c1")
        let request = try XCTUnwrap(SuggestionScheduler.requests(
            for: [PlannedSuggestion(kind: .followUp, fireAt: item.fireAt, followUp: item)]).first)
        XCTAssertEqual(request.content.body, item.text)
        XCTAssertEqual(request.content.categoryIdentifier, SuggestionScheduler.followUpCategoryId)
        XCTAssertEqual(request.content.userInfo["topic"] as? String, "trip")
        XCTAssertEqual(request.content.userInfo["prompt"] as? String, "Make a packing list")
        XCTAssertNil(request.content.userInfo["sessionId"])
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
