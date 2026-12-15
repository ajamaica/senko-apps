import XCTest
@testable import Senko

final class SuggestionDeliveriesTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// A date whose `timeIntervalSince1970` round trip lands on a different `Date` (below a second).
    private let fractional = Date(timeIntervalSinceReferenceDate: 816_000_000.4938267)

    private func id(_ s: PlannedSuggestion) -> String { SuggestionDeliveries.identifier(for: s) }

    func testPastPlannedThatIsNoLongerPendingIsRecordedWithItsKey() {
        let routine = PlannedSuggestion(kind: .makeRoutine, fireAt: now.addingTimeInterval(-60), taskId: "agenda")
        let pickUp = PlannedSuggestion(kind: .pickUp, fireAt: now.addingTimeInterval(-120), sessionId: "s1")
        let history = SuggestionDeliveries.record(.init(), planned: [routine, pickUp], pendingIds: [], now: now, authorized: true)
        XCTAssertEqual(history.deliveries.map(\.kind), [.makeRoutine, .pickUp])
        XCTAssertEqual(history.deliveries.map(\.key), ["agenda", "s1"])
        XCTAssertFalse(history.deliveries.contains { $0.tapped || $0.settled })
    }

    func testStillPendingOrFutureIsNotRecorded() {
        let pending = PlannedSuggestion(kind: .tomorrowBrief, fireAt: now.addingTimeInterval(-60), eventCount: 3)
        let future = PlannedSuggestion(kind: .pickUp, fireAt: now.addingTimeInterval(60), sessionId: "s1")
        let history = SuggestionDeliveries.record(.init(), planned: [pending, future], pendingIds: [id(pending)],
                                                  now: now, authorized: true)
        XCTAssertTrue(history.deliveries.isEmpty)
    }

    func testNothingIsRecordedWithoutNotificationPermission() {
        let past = PlannedSuggestion(kind: .tomorrowBrief, fireAt: now.addingTimeInterval(-60), eventCount: 3)
        let history = SuggestionDeliveries.record(.init(), planned: [past], pendingIds: [], now: now, authorized: false)
        XCTAssertTrue(history.deliveries.isEmpty)
    }

    func testAlreadyRecordedDeliveryIsNotDuplicatedEvenBelowASecond() {
        var history = SuggestionHistory()
        history.deliveries = [.init(kind: .pickUp, fireAt: fractional, key: "s1", tapped: true)]
        let roundTripped = Date(timeIntervalSince1970: fractional.timeIntervalSince1970)
        XCTAssertNotEqual(roundTripped, fractional)
        let planned = PlannedSuggestion(kind: .pickUp, fireAt: roundTripped, sessionId: "s1")
        let result = SuggestionDeliveries.record(history, planned: [planned], pendingIds: [],
                                                 now: fractional.addingTimeInterval(60), authorized: true)
        XCTAssertEqual(result, history)
    }

    func testIdentifierUsesWholeSeconds() {
        let a = PlannedSuggestion(kind: .pickUp, fireAt: fractional, sessionId: "s1")
        let b = PlannedSuggestion(kind: .pickUp, fireAt: Date(timeIntervalSince1970: fractional.timeIntervalSince1970), sessionId: "s1")
        XCTAssertEqual(id(a), id(b))
        XCTAssertEqual(id(a), "senko.suggestion.pick-up.\(Int64(fractional.timeIntervalSince1970.rounded(.down)))")
    }

    func testTapAfterUserInfoRoundTripMarksTheSameDelivery() {
        var history = SuggestionHistory()
        history.deliveries = [.init(kind: .pickUp, fireAt: fractional, key: "s1")]
        // The tap path rebuilds the date from userInfo["fireAt"], a TimeInterval since 1970.
        history.markTapped(kind: .pickUp, fireAt: Date(timeIntervalSince1970: fractional.timeIntervalSince1970), key: "s1")
        XCTAssertEqual(history.deliveries.count, 1)
        XCTAssertTrue(history.deliveries[0].tapped)
    }
}
