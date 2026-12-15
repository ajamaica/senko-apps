import XCTest
@testable import Senko

/// Shared fixtures: src/shared/blocks/track/fixtures (Android: TrackBlockTest).
final class TrackBlockTests: XCTestCase {
    private func fixture(_ name: String) throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("shared/blocks/track/fixtures/\(name)")
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func cases(_ name: String) throws -> [[Any]] {
        let obj = try JSONSerialization.jsonObject(with: Data(fixture(name).utf8)) as? [String: Any]
        return try XCTUnwrap(obj?["cases"] as? [[Any]])
    }

    private func ms(_ d: Date) -> Int { Int((d.timeIntervalSince1970 * 1000).rounded()) }

    func testParsesValidBlock() throws {
        let b = try XCTUnwrap(TrackBlock.parse(fixture("valid.json")))
        XCTAssertEqual(b.kind, .parcel)
        XCTAssertEqual(b.carrier, "DHL")
        XCTAssertEqual(b.id, "JD014600006281230704")
        XCTAssertEqual(b.status, .inTransit)
        XCTAssertEqual(b.eta, .day(year: 2026, month: 10, day: 3))
        XCTAssertEqual(b.route, "Leipzig, DE → Mexico City, MX")
        XCTAssertEqual(b.events.map(\.text), ["Departed facility", "Processed at hub", "Picked up"])
        XCTAssertEqual(b.events[0].time.timeIntervalSince1970, 1_790_799_000, accuracy: 0.001)
        XCTAssertEqual(b.events[0].place, "Leipzig")
        XCTAssertNil(b.events[2].place)
        XCTAssertEqual(b.sourceURL?.host, "www.dhl.com")
        XCTAssertEqual(b.checkedAt.timeIntervalSince1970, 1_790_867_520, accuracy: 0.001)
        XCTAssertEqual(b.refreshPrompt,
                       "Check the latest status of DHL JD014600006281230704 and show it as a track card.")
    }

    func testParsesFlightWithInstantEta() throws {
        let b = try XCTUnwrap(TrackBlock.parse(fixture("flight.json")))
        XCTAssertEqual(b.kind, .flight)
        XCTAssertEqual(b.status, .delayed)
        guard case let .instant(eta)? = b.eta else { return XCTFail("eta should be an instant") }
        XCTAssertEqual(eta.timeIntervalSince1970, 1_790_901_600, accuracy: 0.001)
        XCTAssertEqual(b.route, "MEX → MAD")
        XCTAssertTrue(b.events.isEmpty)
        XCTAssertNil(b.sourceURL)
        XCTAssertEqual(b.checkedAt.timeIntervalSince1970, 1_790_845_920.25, accuracy: 0.001)
    }

    func testInvalidBlocks() throws {
        for name in ["partial.txt", "malformed.json", "missing_checked_at.json", "checked_at_no_offset.json"] {
            XCTAssertNil(TrackBlock.parse(try fixture(name)), name)
        }
    }

    func testByteLimitIsInclusive() throws {
        let over = try fixture("oversize.json")
        XCTAssertGreaterThan(over.utf8.count, TrackBlock.maxBytes)
        XCTAssertNil(TrackBlock.parse(over))
        let at = try fixture("at_limit.json")
        XCTAssertEqual(at.utf8.count, TrackBlock.maxBytes)
        XCTAssertEqual(TrackBlock.parse(at)?.id, "X1")
    }

    func testTopLevelCases() throws {
        let all = try cases("top_level.json")
        XCTAssertGreaterThan(all.count, 25)
        for c in all {
            let body = c[0] as! String, renderable = c[1] as! Bool
            XCTAssertEqual(TrackBlock.parse(body) != nil, renderable, body)
        }
    }

    func testLenientFields() throws {
        let b = try XCTUnwrap(TrackBlock.parse(fixture("lenient.json")))
        XCTAssertEqual(b.kind, .parcel)
        XCTAssertEqual(b.status, .unknown)
        XCTAssertEqual(b.carrier, "An extremely long carrier name that goes")
        XCTAssertEqual(b.id, "ABC123")
        XCTAssertNil(b.eta)
        XCTAssertNil(b.from)
        XCTAssertEqual(b.route, "→ Berlin")
        XCTAssertEqual(b.events.map(\.text), ["Newest", "Middle", "Oldest"])
        XCTAssertEqual(b.events[0].place, "Berlin")
        XCTAssertNil(b.events[1].place)
        XCTAssertNil(b.sourceURL)
    }

    func testTextTrimmingAndCutting() throws {
        let b = try XCTUnwrap(TrackBlock.parse(fixture("text.json")))
        XCTAssertEqual(b.carrier, String(repeating: "c", count: 39) + "d")
        XCTAssertEqual(b.id, String(repeating: "a", count: 63) + "😀")
        XCTAssertNil(b.from)
        XCTAssertEqual(b.to, "Berlin")
        XCTAssertEqual(b.events.count, 2)
        XCTAssertEqual(b.events[0].text, String(repeating: "t", count: 199) + " ")
        XCTAssertEqual(b.events[0].place, String(repeating: "p", count: 79) + "😀")
        XCTAssertEqual(b.events[1].text, String(repeating: "s", count: 200))
        XCTAssertNil(b.events[1].place)
    }

    func testEnumFallbacks() throws {
        let all = try cases("enums_cases.json")
        XCTAssertEqual(all.count, 17)
        for c in all {
            var obj: [String: Any] = ["id": "X1", "checked_at": "2026-10-01T09:12:00Z"]
            if !(c[0] is NSNull) { obj["kind"] = c[0] }
            if !(c[1] is NSNull) { obj["status"] = c[1] }
            let b = try XCTUnwrap(TrackBlock.parse(BlockJSON.serialize(obj)))
            XCTAssertEqual(b.kind.rawValue, c[2] as? String, "\(c)")
            XCTAssertEqual(b.status.rawValue, c[3] as? String, "\(c)")
        }
        XCTAssertEqual(TrackStatus.allCases.count, 10)
    }

    func testEventsSortedStablyNewestFirst() throws {
        let b = try XCTUnwrap(TrackBlock.parse(fixture("events_order.json")))
        XCTAssertEqual(b.events.map(\.text), ["later", "tie-1", "tie-2", "tie-3", "sub-ms", "oldest"])
    }

    func testEventsCapKeepsNewestAfterValidation() throws {
        let b = try XCTUnwrap(TrackBlock.parse(fixture("events_cap.json")))
        XCTAssertEqual(b.events.count, TrackBlock.maxEvents)
        XCTAssertEqual(b.events.first?.text, "e39")
        XCTAssertEqual(b.events.last?.text, "e10")
    }

    func testMinimalBlockAndPromptWithoutCarrier() throws {
        let b = try XCTUnwrap(TrackBlock.parse(#"{"id":"X1","checked_at":"2026-10-01T09:12:00Z"}"#))
        XCTAssertEqual(b.kind, .parcel)
        XCTAssertEqual(b.status, .unknown)
        XCTAssertNil(b.route)
        XCTAssertNil(b.eta)
        XCTAssertTrue(b.events.isEmpty)
        XCTAssertEqual(b.refreshPrompt, "Check the latest status of X1 and show it as a track card.")
    }

    func testInstantCases() throws {
        let all = try cases("instant_cases.json")
        XCTAssertGreaterThan(all.count, 30)
        for c in all {
            let input = c[0] as! String
            let got = TrackBlock.parseInstant(input).map(ms)
            XCTAssertEqual(got, (c[1] as? NSNumber)?.intValue, input)
        }
    }

    func testEtaCases() throws {
        let all = try cases("eta_cases.json")
        XCTAssertEqual(all.count, 12)
        for c in all {
            let input = c[0] as! String
            switch (TrackBlock.parseTime(input), c[1]) {
            case (nil, is NSNull): break
            case let (.day(y, m, d)?, expected as String):
                XCTAssertEqual(String(format: "%04d-%02d-%02d", y, m, d), expected, input)
            case let (.instant(date)?, expected as NSNumber):
                XCTAssertEqual(ms(date), expected.intValue, input)
            default: XCTFail("\(input) -> \(String(describing: TrackBlock.parseTime(input))) expected \(c[1])")
            }
        }
    }

    func testSourceURLCases() throws {
        let all = try cases("source_url_cases.json")
        XCTAssertGreaterThan(all.count, 40)
        for c in all {
            let input = c[0] as! String, valid = c[1] as! Bool
            let url = TrackBlock.safeURL(input)
            XCTAssertEqual(url != nil, valid, input)
            if valid { XCTAssertEqual(url?.absoluteString, input.trimmingCharacters(in: .whitespacesAndNewlines), input) }
        }
        XCTAssertNil(TrackBlock.safeURL(nil))
    }
}
