import XCTest
@testable import Senko

final class SuggestionEventCountsTests: XCTestCase {
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Mexico_City")!
        return c
    }()

    private func at(day: Int, hour: Int, minute: Int = 0) -> Date {
        var parts = DateComponents(year: 2026, month: 11, day: 18 + day, hour: hour, minute: minute)
        parts.timeZone = cal.timeZone
        return cal.date(from: parts)!
    }

    private var now: Date { at(day: 0, hour: 14) }
    private func dayStart(_ offset: Int) -> Date { cal.startOfDay(for: at(day: offset, hour: 12)) }

    private func counts(_ events: [(start: Date, end: Date)]) -> [Date: Int] {
        SuggestionEventCounts.perDay(events, now: now, days: 14, calendar: cal)
    }

    func testCountsEachOfTheNextFourteenDays() {
        let result = counts([])
        XCTAssertEqual(Set(result.keys), Set((1...14).map(dayStart)))
        XCTAssertEqual(Set(result.values), [0])
    }

    func testTimedEventsCountOnTheirDay() {
        let result = counts([
            (at(day: 1, hour: 9), at(day: 1, hour: 10)),
            (at(day: 1, hour: 15), at(day: 1, hour: 16)),
            (at(day: 2, hour: 23, minute: 30), at(day: 2, hour: 23, minute: 45)),
            (at(day: 0, hour: 18), at(day: 0, hour: 19)),
        ])
        XCTAssertEqual(result[dayStart(1)], 2)
        XCTAssertEqual(result[dayStart(2)], 1)
        XCTAssertEqual(result[dayStart(3)], 0)
        XCTAssertNil(result[dayStart(0)], "today is not counted")
    }

    func testAnEventCountsOnEveryDayItOverlaps() {
        // Day 3 22:00 to day 5 01:00 touches days 3, 4 and 5; an end exactly at midnight does not reach the next day.
        let result = counts([
            (at(day: 3, hour: 22), at(day: 5, hour: 1)),
            (at(day: 7, hour: 0), at(day: 8, hour: 0)),
        ])
        XCTAssertEqual([3, 4, 5, 6].map { result[dayStart($0)] }, [1, 1, 1, 0])
        XCTAssertEqual([7, 8].map { result[dayStart($0)] }, [1, 0])
    }

    func testAZeroLengthEventCountsOnItsDay() {
        let midnight = dayStart(9)
        XCTAssertEqual(counts([(midnight, midnight)])[midnight], 1)
        XCTAssertEqual(counts([(midnight, midnight)])[dayStart(8)], 0)
    }
}
