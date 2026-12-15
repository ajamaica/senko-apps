import XCTest
@testable import Senko

/// Shared fixtures: src/shared/blocks/clock/fixtures (Android: ClockBlockTest).
final class ClockBlockTests: XCTestCase {
    func testFixtureCases() throws {
        for c in try SharedBlockFixtures.blockCases("clock") {
            let b = ClockBlock.parse(c.body)
            guard let e = c.expect else { XCTAssertNil(b, c.name); continue }
            let block = try XCTUnwrap(b, c.name)
            XCTAssertEqual(block.title, e.fixtureString("title"), c.name)
            let places = try XCTUnwrap(e["places"] as? [[String: Any]], c.name)
            XCTAssertEqual(block.places.count, places.count, c.name)
            for (i, p) in places.enumerated() where i < block.places.count {
                XCTAssertEqual(block.places[i].zoneID, p.fixtureString("tz"), "\(c.name) #\(i)")
                XCTAssertEqual(block.places[i].label, p.fixtureString("label"), "\(c.name) #\(i)")
                XCTAssertEqual(block.places[i].displayLabel, p.fixtureString("display"), "\(c.name) #\(i)")
            }
        }
    }

    func testOffsetCases() throws {
        for entry in try SharedBlockFixtures.cases("clock", "offset_cases.json") {
            let c = try XCTUnwrap(entry as? [Any])
            let minutes = try XCTUnwrap(c[0] as? NSNumber).intValue
            XCTAssertEqual(ClockCardModel.offsetText(minutes: minutes), c[1] as? String, "minutes \(minutes)")
        }
    }

    func testDayCases() throws {
        let iso = ISO8601DateFormatter()
        for entry in try SharedBlockFixtures.cases("clock", "day_cases.json") {
            let c = try XCTUnwrap(entry as? [Any])
            let now = try XCTUnwrap(iso.date(from: try XCTUnwrap(c[0] as? String)))
            let device = try XCTUnwrap(TimeZone(identifier: try XCTUnwrap(c[1] as? String)))
            let zone = try XCTUnwrap(TimeZone(identifier: try XCTUnwrap(c[2] as? String)))
            XCTAssertEqual(ClockCardModel.dayDelta(zone, device: device, now: now), (c[3] as? NSNumber)?.intValue, "\(c)")
        }
    }

    func testZonesAndHeights() throws {
        let utc = TimeZone(secondsFromGMT: 0)!
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-01-15T12:00:00Z"))
        let tokyo = ClockPlace(zoneID: "Asia/Tokyo", label: nil).timeZone(device: utc)
        XCTAssertEqual(ClockCardModel.offsetMinutes(tokyo, device: utc, now: now), 540)
        XCTAssertEqual(ClockPlace(zoneID: "GMT", label: nil).timeZone(device: tokyo).secondsFromGMT(for: now), 0)
        XCTAssertEqual(ClockPlace(zoneID: nil, label: nil).timeZone(device: tokyo), tokyo)
        XCTAssertEqual(ClockCardModel.cardHeight(for: ClockBlock(title: "T", places: [ClockPlace(), ClockPlace(zoneID: "UTC")])), 28 + 44 * 2 + 12)
        XCTAssertEqual(ClockCardModel.cardHeight(for: ClockBlock(title: nil, places: [ClockPlace()])), 44 + 12)
    }

    func testRegistered() {
        XCTAssertTrue(RichBlockRegistry.renderer(for: "clock") == ClockBlockRenderer.self)
    }
}
