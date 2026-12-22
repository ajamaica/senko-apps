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
}
