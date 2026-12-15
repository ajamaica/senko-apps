import XCTest
@testable import Senko

/// Shared fixtures: src/shared/blocks/trip/fixtures (Android: TripBlockTest).
final class TripBlockTests: XCTestCase {
    func testFixtureCases() throws {
        for c in try SharedBlockFixtures.blockCases("trip") {
            let b = TripBlock.parse(c.body)
            guard let e = c.expect else { XCTAssertNil(b, c.name); continue }
            let block = try XCTUnwrap(b, c.name)
            XCTAssertEqual(block.title, e.fixtureString("title"), c.name)
            let days = try XCTUnwrap(e["days"] as? [[String: Any]], c.name)
            XCTAssertEqual(block.days.count, days.count, c.name)
            for (d, ed) in days.enumerated() where d < block.days.count {
                let day = block.days[d]
                XCTAssertEqual(day.date, ed.fixtureString("date"), "\(c.name) day \(d)")
                XCTAssertEqual(day.label, ed.fixtureString("label"), "\(c.name) day \(d)")
                let items = try XCTUnwrap(ed["items"] as? [[Any]], c.name)
                let expected = items.map { $0.map { $0 as? String } }
                let actual = day.items.map { [$0.kind.rawValue, $0.time, $0.end, $0.title, $0.detail, $0.address, $0.url?.absoluteString] }
                XCTAssertEqual(actual, expected, "\(c.name) day \(d)")
            }
            let first = block.days.flatMap(\.items).first { $0.address != nil }
            XCTAssertEqual(first?.mapsURL?.absoluteString, e.fixtureString("maps_ios"), c.name)
        }
    }

    func testShownDayCases() throws {
        for entry in try SharedBlockFixtures.cases("trip", "shown_day_cases.json") {
            let c = try XCTUnwrap(entry as? [Any])
            let today = try XCTUnwrap(c[0] as? String), dates = try XCTUnwrap(c[1] as? [String])
            XCTAssertEqual(TripCardModel.shownDay(dates, today: today), (c[2] as? NSNumber)?.intValue, "\(c)")
        }
    }

    func testLayout() throws {
        let b = try XCTUnwrap(TripBlock.parse(#"{"days":[{"date":"2026-10-24","items":[{"title":"a","time":"07:45","end":"09:00"},{"title":"b"}]},{"date":"2026-10-25","items":[{"title":"c"}]}]}"#))
        XCTAssertEqual(TripCardModel.rows(b), 2)
        XCTAssertEqual(TripCardModel.cardHeight(for: b), 12 + 44 + 22 + 26 * 2 + 28)
        XCTAssertEqual(b.itemCount, 3)
        XCTAssertEqual(b.days[0].items[0].timeRange, "07:45–09:00")
        XCTAssertNil(b.days[0].items[1].timeRange)
    }

    func testRegistered() {
        XCTAssertTrue(RichBlockRegistry.renderer(for: "trip") == TripBlockRenderer.self)
    }
}
