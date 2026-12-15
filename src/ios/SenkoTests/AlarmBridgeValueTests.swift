import XCTest
@testable import Senko

final class AlarmBridgeValueTests: XCTestCase {
    private let id = UUID(uuidString: "A0000000-0000-0000-0000-000000000001")!
    private let date = ISO8601DateFormatter().date(from: "2026-11-05T13:30:00Z")!

    func testFixedMappingHasOnlyContractKeys() {
        let row = AlarmBridgeEntry(id: id, state: .scheduled, countdown: nil, schedule: .fixed(date), label: "Wake")
        XCTAssertEqual(row.object as NSDictionary, ["id": id.uuidString, "label": "Wake", "state": "scheduled",
            "schedule_type": "fixed", "fire_date": "2026-11-05T13:30:00Z"] as NSDictionary)
    }
    func testWeeklyDaysAreUniqueAndSundayFirst() {
        let row = AlarmBridgeEntry(id: id, state: .scheduled, countdown: nil,
            schedule: .relative(hour: 7, minute: 5, weekdays: [.friday, .monday, .sunday, .monday]), label: "")
        XCTAssertEqual(row.object as NSDictionary, ["id": id.uuidString, "state": "scheduled", "schedule_type": "relative",
            "time": "07:05", "repeat_days": ["Sun", "Mon", "Fri"]] as NSDictionary)
    }
    func testNonRepeatingRelativeOmitsDays() {
        let row = AlarmBridgeEntry(id: id, state: .scheduled, countdown: nil,
            schedule: .relative(hour: 23, minute: 0, weekdays: nil), label: nil)
        XCTAssertEqual(row.time, "23:00")
        XCTAssertNil(row.object["repeat_days"])
    }
    func testCountdownUsesConfiguredWholeSecondsAndExplicitPausedState() {
        let row = AlarmBridgeEntry(id: id, state: .paused, countdown: 90.9, schedule: .none, label: nil)
        XCTAssertEqual(row.object as NSDictionary, ["id": id.uuidString, "state": "paused", "schedule_type": "timer", "countdown_seconds": 90] as NSDictionary)
    }
    func testPostAlertOnlyCountdownStillMapsAsTimer() {
        let row = AlarmBridgeEntry(id: id, state: .paused, countdown: nil, schedule: .none, label: nil, hasCountdown: true)
        XCTAssertEqual(row.object as NSDictionary, ["id": id.uuidString, "state": "paused", "schedule_type": "timer"] as NSDictionary)
    }
    func testAbsentScheduleAndCountdownOmitScheduleKey() {
        let row = AlarmBridgeEntry(id: id, state: .unknown, countdown: nil, schedule: .none, label: nil)
        XCTAssertEqual(row.object as NSDictionary, ["id": id.uuidString, "state": "unknown"] as NSDictionary)
    }
    func testFutureInvalidCountdownDoesNotTrap() {
        for duration in [Double.infinity, .nan, Double.greatestFiniteMagnitude] {
            let row = AlarmBridgeEntry(id: id, state: .unknown, countdown: duration, schedule: .unknown, label: nil)
            XCTAssertNil(row.countdownSeconds)
            XCTAssertEqual(row.scheduleType, "unknown")
        }
    }
    func testScheduleUsesSuppliedCalendarAndNormalizesMode() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Mexico_City")!
        for mode in ["daily", " Daily ", "WEEKDAYS"] {
            let choice = AlarmScheduleChoice(fireDate: date, repeatMode: mode, calendar: calendar)
            guard case .relative(let hour, let minute, let days) = choice.schedule else { return XCTFail("Expected relative schedule") }
            XCTAssertEqual(hour, 7); XCTAssertEqual(minute, 30)
            XCTAssertEqual(days, mode == "WEEKDAYS" ? [.monday, .tuesday, .wednesday, .thursday, .friday] : AlarmScheduleChoice.days)
            XCTAssertEqual(choice.repeatMode, mode.trimmingCharacters(in: .whitespaces).lowercased())
        }
        for mode in ["none", "weekly", "", "unknown"] {
            let choice = AlarmScheduleChoice(fireDate: date, repeatMode: mode, calendar: calendar)
            guard case .fixed(let fixed) = choice.schedule else { return XCTFail("Expected fixed schedule") }
            XCTAssertEqual(fixed, date); XCTAssertEqual(choice.repeatMode, "none")
        }
    }
    func testInvalidCancellationCompletesExactlyOnceInline() {
        var calls = 0
        AlarmOffloadBridge.cancelAlarm(withId: "next") { ok, error in
            calls += 1
            XCTAssertFalse(ok)
            let error = error as NSError?
            XCTAssertEqual(error?.domain, "AlarmOffload")
            XCTAssertEqual(error?.code, -1)
            XCTAssertEqual(error?.localizedDescription, "Invalid alarm ID")
        }
        XCTAssertEqual(calls, 1)
    }
    func testInvalidDurationsFailBeforeScheduling() async {
        for duration in [Double.infinity, -.infinity, .nan, 0, -5, 31_536_001, .greatestFiniteMagnitude] {
            let (value, error): (AlarmBridgeCreation?, Error?) = await withCheckedContinuation { continuation in
                AlarmOffloadBridge.scheduleTimer(withId: id.uuidString, duration: duration, label: "Must not schedule") {
                    continuation.resume(returning: ($0, $1))
                }
            }
            XCTAssertNil(value)
            let ns = error as NSError?
            XCTAssertEqual(ns?.domain, "AlarmOffload")
            XCTAssertEqual(ns?.code, -2)
            XCTAssertEqual(ns?.localizedDescription, "Invalid timer duration")
        }
    }
    func testTypedUIAdapterPreservesDictionarySemantics() {
        let values: [AlarmScheduleValue] = [.none, .unknown, .fixed(date), .relative(hour: 7, minute: 5, weekdays: [.friday, .sunday])]
        for schedule in values {
            for countdown in [nil, Optional(90.9)] {
                let row = AlarmBridgeEntry(id: id, state: .scheduled, countdown: countdown, schedule: schedule, label: "Wake")
                XCTAssertEqual(AlarmItem(record: row), AlarmItem(dict: row.object))
            }
        }
    }
}
