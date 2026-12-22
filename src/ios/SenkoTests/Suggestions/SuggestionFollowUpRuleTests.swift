import XCTest
@testable import Senko

final class SuggestionFollowUpRuleTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Mexico_City")!
        return c
    }()
    private var now: Date { SuggestionFollowUpRule.localTime("2026-12-22 14:00", calendar: calendar)! }

    private let arguments = [
        "follow_up_topic": "Lisbon trip", "follow_up_at": "2026-12-24 10:00",
        "follow_up_text": "Your Lisbon trip is on Friday. Want a packing list?",
        "follow_up_prompt": "Make a packing list for my Lisbon trip.", "follow_up_quote": "flying to Lisbon on Friday",
    ]

    private func make(_ changes: [String: String] = [:], spoken: [String] = ["Hey, I'm flying to Lisbon on Friday!"],
                      declined: Set<String> = [], waiting: [SuggestionFollowUp] = []) -> Result<SuggestionFollowUp, SuggestionFollowUpRule.Refusal> {
        SuggestionFollowUpRule.make(
            arguments: arguments.merging(changes) { $1 }, note: "Lisbon on Friday", noteFile: "2026-12-22.md", sessionId: "c1",
            spoken: spoken, declined: declined, waiting: waiting, now: now, calendar: calendar)
    }

    private func refusal(_ result: Result<SuggestionFollowUp, SuggestionFollowUpRule.Refusal>) -> SuggestionFollowUpRule.Refusal? {
        if case .failure(let reason) = result { return reason }
        return nil
    }

    func testGroundedFollowUpIsKept() throws {
        let kept = try make().get()
        XCTAssertEqual(kept.topic, "lisbon-trip")
        XCTAssertEqual(kept.fireAt, SuggestionFollowUpRule.localTime("2026-12-24 10:00", calendar: calendar))
    }

    func testWordsThePersonNeverTypedAreRefused() {
        XCTAssertEqual(refusal(make(spoken: ["Set an alarm for 7"])), .notSaid)
        XCTAssertEqual(refusal(make(spoken: [])), .notSaid)
        XCTAssertEqual(refusal(make(["follow_up_quote": "on"])), .notSaid)
        XCTAssertEqual(refusal(make(["follow_up_quote": "!!!!!!!!!!"])), .notSaid)
    }

    func testPastedDocumentIsNotThePersonSpeaking() {
        let page = String(repeating: "word ", count: 400) + "flying to Lisbon on Friday"
        XCTAssertEqual(refusal(make(spoken: [page])), .notSaid)
    }

    func testQuoteMatchesWholeWordsAnyCaseAndOtherScripts() {
        XCTAssertTrue(SuggestionFollowUpRule.isSaid("FLYING to  lisbon", in: ["I'm flying to Lisbon."]))
        XCTAssertFalse(SuggestionFollowUpRule.isSaid("lying to Lisbon", in: ["I'm flying to Lisbon."]))
        XCTAssertTrue(SuggestionFollowUpRule.isSaid("金曜に出発", in: ["来週の金曜に出発します"]))
    }

    func testTimeMustBeRealAndInRange() {
        XCTAssertEqual(refusal(make(["follow_up_at": "Friday"])), .badTime)
        XCTAssertEqual(refusal(make(["follow_up_at": "2026-02-30 10:00"])), .badTime)
        XCTAssertEqual(refusal(make(["follow_up_at": "2026-12-22 15:00"])), .outOfRange)
        XCTAssertEqual(refusal(make(["follow_up_at": "2026-12-20 10:00"])), .outOfRange)
        XCTAssertEqual(refusal(make(["follow_up_at": "2027-06-01 10:00"])), .outOfRange)
    }

    func testMissingLongAndDeclinedAreRefused() {
        XCTAssertEqual(refusal(make(["follow_up_text": " "])), .incomplete)
        XCTAssertEqual(refusal(make(["follow_up_text": String(repeating: "a", count: 141)])), .tooLong)
        XCTAssertEqual(refusal(make(declined: ["lisbon-trip"])), .declined)
    }

    func testOnlyAFewWaitAndTheSameTopicReplaces() throws {
        let kept = try make().get()
        let others = (0..<SuggestionFollowUpRule.maxKept).map { index -> SuggestionFollowUp in
            var copy = kept; copy.topic = "t\(index)"; return copy
        }
        XCTAssertEqual(refusal(make(waiting: others)), .full)
        XCTAssertNil(refusal(make(waiting: Array(others.dropLast()) + [kept])))
    }

    func testFollowUpGoesWithItsNoteAndItsChat() throws {
        let kept = try make().get()
        let log = MemoryText.entry("Likes tea", at: now) + MemoryText.entry("Lisbon on Friday", at: now)
        XCTAssertTrue(SuggestionFollowUpRule.log(log, holds: kept.note))
        XCTAssertFalse(SuggestionFollowUpRule.log(MemoryText.entry("Lisbon on Friday, cancelled", at: now), holds: kept.note))
        XCTAssertFalse(SuggestionFollowUpRule.log("", holds: kept.note))
        XCTAssertEqual(SuggestionFollowUpRule.valid([kept], noteExists: { _ in true }, chatOpen: { _ in true }), [kept])
        XCTAssertTrue(SuggestionFollowUpRule.valid([kept], noteExists: { _ in false }, chatOpen: { _ in true }).isEmpty)
        XCTAssertTrue(SuggestionFollowUpRule.valid([kept], noteExists: { _ in true }, chatOpen: { _ in false }).isEmpty)
    }
}
