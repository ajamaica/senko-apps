import XCTest
@testable import Senko

final class SuggestionCandidatesTests: XCTestCase {
    private let use = [Date(timeIntervalSince1970: 1_800_000_000)]
    private let prompts = [
        "agenda": "Show my upcoming calendar events for today.",
        "weather": "Check the weather at my location.",
        "rewrite": "Ask me for a message and the tone I want, then prepare a revised draft.",
        "device": "Check available device information, including battery and storage if supported.",
        "web": "Summarize a link.", "research": "Research a topic.", "flappy": "Build a game.",
        "translate": "Translate text.",
    ]
    private let all: (TaskAccess) -> Bool = { _ in true }

    private func routines(uses: [String: [Date]], routinePrompts: Set<String> = [], prompts: [String: String]? = nil,
                          granted: ((TaskAccess) -> Bool)? = nil) -> Set<String> {
        SuggestionCandidates.routines(recentUses: uses, taskPrompts: prompts ?? self.prompts,
                                      routinePrompts: routinePrompts, granted: granted ?? all)
    }

    func testRoutineCandidateIsUsedUnattendedPresentAndGranted() {
        XCTAssertEqual(routines(uses: ["agenda": use, "device": use]), ["agenda", "device"])
    }

    func testAttendedTaskIsNoRoutineCandidate() {
        XCTAssertEqual(routines(uses: ["rewrite": use]), [])
    }

    func testUnusedOrMissingTaskIsNoRoutineCandidate() {
        XCTAssertEqual(routines(uses: ["agenda": []]), [])
        XCTAssertEqual(routines(uses: ["location": use]), [], "no such task in the list")
    }

    func testTaskWithAnExistingRoutineIsNoCandidate() {
        XCTAssertEqual(routines(uses: ["agenda": use, "device": use], routinePrompts: [prompts["agenda"]!]), ["device"])
    }

    func testRoutineCandidateNeedsItsAccessGranted() {
        let noCalendar: (TaskAccess) -> Bool = { $0 != .calendar }
        XCTAssertEqual(routines(uses: ["agenda": use, "weather": use, "device": use], granted: noCalendar),
                       ["weather", "device"])
    }

    private func tryThis(known: Set<String>? = nil, everUsed: Set<String> = [], history: SuggestionHistory = .init(),
                         granted: ((TaskAccess) -> Bool)? = nil) -> [String] {
        SuggestionCandidates.tryThis(known: known ?? Set(prompts.keys), everUsed: everUsed, history: history,
                                     granted: granted ?? all)
    }

    func testTryThisFollowsTheOrderAndSkipsMissingTasks() {
        XCTAssertEqual(tryThis(), ["agenda", "weather", "web", "research", "flappy", "translate", "rewrite"])
        XCTAssertEqual(tryThis(known: ["rewrite", "web"]), ["web", "rewrite"])
    }

    func testTryThisSkipsTasksWithoutAccessAndUsedTasks() {
        let noLocation: (TaskAccess) -> Bool = { $0 != .location }
        XCTAssertEqual(tryThis(everUsed: ["agenda", "web"], granted: noLocation),
                       ["research", "flappy", "translate", "rewrite"])
    }

    func testTryThisSkipsTasksOfferedBefore() {
        var history = SuggestionHistory()
        history.deliveries = [
            .init(kind: .tryThis, fireAt: Date(timeIntervalSince1970: 1_799_000_000), key: "agenda"),
            .init(kind: .makeRoutine, fireAt: Date(timeIntervalSince1970: 1_799_100_000), key: "weather"),
            .init(kind: .tryThis, fireAt: Date(timeIntervalSince1970: 1_799_200_000), key: nil),
        ]
        XCTAssertEqual(tryThis(history: history).first, "weather")
        XCTAssertFalse(tryThis(history: history).contains("agenda"))
    }

    func testTryThisDeliveryIsKeyedByItsTask() {
        XCTAssertEqual(SuggestionHistory.key(kind: .tryThis, taskId: "web", sessionId: nil), "web")
        XCTAssertEqual(SuggestionHistory.key(kind: .makeRoutine, taskId: "agenda", sessionId: nil), "agenda")
        XCTAssertEqual(SuggestionHistory.key(kind: .pickUp, taskId: nil, sessionId: "s1"), "s1")
        XCTAssertNil(SuggestionHistory.key(kind: .tomorrowBrief, taskId: "x", sessionId: "y"))
    }
}
