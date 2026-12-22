import XCTest
@testable import Senko

@MainActor
final class SuggestionRouterTests: XCTestCase {
    private let task = SenkoHomeTask(id: "agenda", category: "Calendar", title: "Check my schedule", icon: "calendar",
                                     prompt: "Show my upcoming calendar events for today.", hint: "")

    private func route(_ info: [AnyHashable: Any], action: String = "com.apple.UNNotificationDefaultActionIdentifier",
                       task: SenkoHomeTask? = nil, session: Bool = true) -> SuggestionRoute? {
        let found = task ?? self.task
        return SuggestionRouter.route(userInfo: info, actionId: action,
                                      taskExists: { $0 == found.id ? found : nil }, sessionExists: { _ in session })
    }

    private let mexicoCity = TimeZone(identifier: "America/Mexico_City")!

    /// Wednesday 2026-11-25, 20:00 in Mexico City.
    private var briefFireAt: Date {
        var parts = DateComponents(year: 2026, month: 11, day: 25, hour: 20)
        parts.timeZone = mexicoCity
        return Calendar(identifier: .gregorian).date(from: parts)!
    }

    func testTomorrowBriefSendsTheBriefPrompt() {
        let info: [AnyHashable: Any] = ["suggestion": "tomorrow-brief", "fireAt": briefFireAt.timeIntervalSince1970]
        let found = task
        XCTAssertEqual(
            SuggestionRouter.route(userInfo: info, actionId: "com.apple.UNNotificationDefaultActionIdentifier",
                                   taskExists: { $0 == found.id ? found : nil }, sessionExists: { _ in true },
                                   timeZone: mexicoCity),
            .sendNewChat(prompt: "Prepare a short brief of my calendar events for Thursday, 2026-11-26: times, places, and anything I should get ready."))
    }

    func testBriefPromptNamesTheDayAfterTheFireTimeNotTheTapDay() {
        // Fired Wednesday 20:00; tapped Thursday morning, the brief is still about Thursday.
        XCTAssertEqual(
            SuggestionCopy.briefPrompt(fireAt: briefFireAt, timeZone: mexicoCity),
            "Prepare a short brief of my calendar events for Thursday, 2026-11-26: times, places, and anything I should get ready.")
        // 23:30 on the last day of a month still names the next day in the device's zone.
        var parts = DateComponents(year: 2026, month: 11, day: 30, hour: 23, minute: 30)
        parts.timeZone = mexicoCity
        let late = Calendar(identifier: .gregorian).date(from: parts)!
        XCTAssertEqual(
            SuggestionCopy.briefPrompt(fireAt: late, timeZone: mexicoCity),
            "Prepare a short brief of my calendar events for Tuesday, 2026-12-01: times, places, and anything I should get ready.")
    }

    func testTryThisDraftsTheTaskPrompt() {
        XCTAssertEqual(route(["suggestion": "try-this", "taskId": "agenda"]), .draftNewChat(prompt: task.prompt))
    }

    func testFollowUpDraftsAndNeverSends() {
        XCTAssertEqual(route(["suggestion": "follow-up", "topic": "trip", "prompt": "Make a packing list"]),
                       .draftNewChat(prompt: "Make a packing list"))
        XCTAssertEqual(route(["suggestion": "follow-up", "topic": "trip"]), .home)
    }

    func testNotUsefulDeclinesTheTopic() {
        XCTAssertEqual(route(["suggestion": "follow-up", "topic": "trip", "prompt": "p"], action: SuggestionScheduler.declineActionId),
                       .decline(topic: "trip"))
    }

    func testPickUpOpensTheSession() {
        XCTAssertEqual(route(["suggestion": "pick-up", "sessionId": "s1"]), .openSession(id: "s1"))
    }

    func testMakeRoutineCarriesTitleAndPrompt() {
        XCTAssertEqual(route(["suggestion": "make-routine", "taskId": "agenda"]),
                       .routineEditor(name: "Check my schedule", prompt: task.prompt))
    }

    func testStopActionMapsToStopOfTheKind() {
        for kind in SuggestionKind.allCases {
            XCTAssertEqual(route(["suggestion": kind.rawValue], action: SuggestionScheduler.stopActionId), .stop(kind))
        }
    }

    func testMissingTaskOrSessionGoesHome() {
        XCTAssertEqual(route(["suggestion": "try-this", "taskId": "gone"]), .home)
        XCTAssertEqual(route(["suggestion": "make-routine", "taskId": "gone"]), .home)
        XCTAssertEqual(route(["suggestion": "pick-up", "sessionId": "s1"], session: false), .home)
        XCTAssertEqual(route(["suggestion": "pick-up"]), .home)
    }

    func testNonSuggestionReturnsNil() {
        XCTAssertNil(route(["sessionId": "s1"]))
        XCTAssertNil(route(["suggestion": "unknown"]))
    }

    func testMarkTappedUpdatesAMatchingDelivery() {
        let at = Date(timeIntervalSince1970: 1_000)
        var history = SuggestionHistory()
        history.deliveries = [.init(kind: .tryThis, fireAt: at, key: nil)]
        history.markTapped(kind: .tryThis, fireAt: at, key: nil)
        XCTAssertEqual(history.deliveries.count, 1)
        XCTAssertTrue(history.deliveries[0].tapped)
    }

    func testMarkTappedAppendsWhenTheDeliveryIsNotRecordedYet() {
        let at = Date(timeIntervalSince1970: 2_000)
        var history = SuggestionHistory()
        history.deliveries = [.init(kind: .pickUp, fireAt: at, key: "s0")]
        history.markTapped(kind: .makeRoutine, fireAt: at, key: "agenda")
        XCTAssertEqual(history.deliveries.count, 2)
        XCTAssertFalse(history.deliveries[0].tapped)
        XCTAssertEqual(history.deliveries[1].key, "agenda")
        XCTAssertTrue(history.deliveries[1].tapped)
    }
}
