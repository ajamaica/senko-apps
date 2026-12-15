import XCTest
@testable import Senko

final class AgendaBlockTests: XCTestCase {
    private let tz = TimeZone(secondsFromGMT: -21_600)!

    private func fixture(_ name: String) throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("shared/blocks/agenda/fixtures/\(name)")
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func date(_ iso: String) -> Date { CalendarBlockDates.parse(iso)! }

    func testParsesValidBlockAndDropsInvalidEvents() throws {
        let block = try XCTUnwrap(AgendaBlock.parse(fixture("valid.json"), timeZone: tz))
        XCTAssertEqual(block.title, "Today")
        XCTAssertFalse(block.draft)
        XCTAssertEqual(block.events.map(\.title), ["Dentist", "Team sync", "Holiday", "Numeric id"])
        XCTAssertEqual(block.events.map(\.id), ["ABC123", "DEF456", "HOL1", nil])
        XCTAssertEqual(block.events.map(\.color), ["#3B82F6", nil, "#22C55E", nil])
        XCTAssertEqual(block.events[0].start, date("2026-10-01T21:00:00Z"))
        XCTAssertEqual(block.events[0].end, date("2026-10-01T22:00:00Z"))
        XCTAssertEqual(block.events[0].location, "Av. Reforma 222")
        XCTAssertEqual(block.events[0].calendar, "Personal")
        XCTAssertTrue(block.events[2].allDay)
        XCTAssertNil(block.events[3].end)
    }

    func testDraftKeepsOneEventWithoutId() throws {
        let block = try XCTUnwrap(AgendaBlock.parse(fixture("draft.json"), timeZone: tz))
        XCTAssertTrue(block.draft)
        XCTAssertEqual(block.events.count, 1)
        XCTAssertNil(block.events[0].id)
        XCTAssertEqual(block.events[0].title, "Lunch with Ana")
    }

    func testInvalidBlocksFallBackToCode() throws {
        for name in ["draft_two_events.json", "future_version.json", "malformed.json", "partial.txt", "oversize.json"] {
            XCTAssertNil(AgendaBlock.parse(try fixture(name), timeZone: tz), name)
        }
        XCTAssertGreaterThan(try fixture("oversize.json").utf8.count, AgendaBlock.maxBytes)
    }

    func testEmptyEventsIsValid() throws {
        let block = try XCTUnwrap(AgendaBlock.parse(fixture("empty.json"), timeZone: tz))
        XCTAssertTrue(block.events.isEmpty)
    }

    func testCreateArgsMatchSharedFixture() throws {
        struct Fixture: Decodable {
            struct Case: Decodable { var fixture: String; var ios: [String]; var android: [String] }
            var offset_seconds: Int; var cases: [Case]
        }
        let f = try JSONDecoder().decode(Fixture.self, from: Data(fixture("create_args.json").utf8))
        let zone = TimeZone(secondsFromGMT: f.offset_seconds)!
        XCTAssertEqual(f.cases.count, 6)
        for c in f.cases {
            let block = try XCTUnwrap(AgendaBlock.parse(fixture(c.fixture), timeZone: zone), c.fixture)
            XCTAssertEqual(AgendaBlock.createArgs(for: block.events[0], timeZone: zone), c.ios, c.fixture)
        }
    }

    func testTimedEventWithoutEndUsesOneHour() {
        let e = AgendaEvent(id: nil, title: "Call", start: date("2026-10-03T13:00:00-06:00"), end: nil,
                            allDay: false, location: nil, calendar: nil, color: nil)
        XCTAssertEqual(AgendaBlock.createArgs(for: e, timeZone: tz),
                       ["create", "--title", "Call", "--start", "2026-10-03T13:00:00-06:00", "--end", "2026-10-03T14:00:00-06:00"])
    }

    func testFencedMarkdownRoundTrips() throws {
        let block = try XCTUnwrap(AgendaBlock.parse(fixture("valid.json"), timeZone: tz))
        let md = block.fencedMarkdown(timeZone: tz)
        XCTAssertTrue(md.hasPrefix("```agenda\n"))
        XCTAssertTrue(md.hasSuffix("\n```"))
        let body = String(md.dropFirst("```agenda\n".count).dropLast("\n```".count))
        XCTAssertEqual(AgendaBlock.parse(body, timeZone: tz), block)
    }

    func testFittingCapsEventsTitlesAndBytes() throws {
        let events = (0..<60).map { i in
            AgendaEvent(id: "id\(i)", title: String(repeating: "t", count: 300), start: date("2026-10-01T09:00:00-06:00"),
                        end: nil, allDay: false, location: String(repeating: "l", count: 300), calendar: "Work", color: "#abcdef")
        }
        let block = try XCTUnwrap(AgendaBlock.fitting(events, title: nil, draft: false, timeZone: tz))
        XCTAssertLessThanOrEqual(block.events.count, AgendaBlock.maxEvents)
        XCTAssertLessThanOrEqual(block.body(timeZone: tz).utf8.count, AgendaBlock.maxBytes)
        XCTAssertEqual(block.events[0].title.count, AgendaBlock.maxTitle)
        XCTAssertEqual(block.events[0].location?.count, AgendaBlock.maxLocation)
        XCTAssertEqual(block.events[0].color, "#ABCDEF")
        XCTAssertNil(AgendaBlock.fitting([], title: nil, draft: true, timeZone: tz))
        XCTAssertEqual(AgendaBlock.fitting([], title: nil, draft: false, timeZone: tz)?.events, [])
    }

    func testCreatedEventIdReadsEnvelopeAndRawOutput() {
        XCTAssertEqual(AgendaBlock.createdEventId(fromOutput: #"{"ok":true,"data":{"id":"E1","title":"x"}}"#), "E1")
        XCTAssertEqual(AgendaBlock.createdEventId(fromOutput: "{\"id\": 123}\n"), "123")
        XCTAssertNil(AgendaBlock.createdEventId(fromOutput: #"{"id": -1}"#))
        XCTAssertNil(AgendaBlock.createdEventId(fromOutput: #"{"ok":true,"data":{"id":""}}"#))
        XCTAssertNil(AgendaBlock.createdEventId(fromOutput: "saved"))
    }

    func testCalshowURLUsesWholeSecondsSince2001() {
        XCTAssertEqual(AgendaBlock.calshowURL(for: Date(timeIntervalSinceReferenceDate: 812_000_000.7)).absoluteString,
                       "calshow:812000000")
    }

    func testNormalizedColor() {
        XCTAssertEqual(AgendaBlock.normalizedColor("#3b82f6"), "#3B82F6")
        XCTAssertNil(AgendaBlock.normalizedColor("3B82F6"))
        XCTAssertNil(AgendaBlock.normalizedColor("#3B82F"))
        XCTAssertNil(AgendaBlock.normalizedColor("#GGGGGG"))
    }

    // MARK: Table-driven and limit fixtures

    private let utc = TimeZone(secondsFromGMT: 0)!

    func testDateCasesFixture() throws {
        struct Cases: Decodable { var cases: [[JSONValue]] }
        let cases = try JSONDecoder().decode(Cases.self, from: Data(fixture("date_cases.json").utf8)).cases
        XCTAssertFalse(cases.isEmpty)
        for c in cases {
            guard case .string(let input) = c[0] else { return XCTFail("bad case") }
            var expected: Int64?
            if case .number(let n) = c[1] { expected = Int64(n) }
            let got = CalendarBlockDates.parse(input, timeZone: utc).map { Int64(($0.timeIntervalSince1970 * 1000).rounded()) }
            XCTAssertEqual(got, expected, input)
        }
    }

    func testTopLevelFixture() throws {
        struct Cases: Decodable { var cases: [[JSONValue]] }
        let cases = try JSONDecoder().decode(Cases.self, from: Data(fixture("top_level.json").utf8)).cases
        XCTAssertFalse(cases.isEmpty)
        for c in cases {
            guard case .string(let body) = c[0], case .bool(let renderable) = c[1] else { return XCTFail("bad case") }
            XCTAssertEqual(AgendaBlock.parse(body, timeZone: utc) != nil, renderable, body)
        }
    }

    func testLimitsKeepFirstFiftyValidEvents() throws {
        let block = try XCTUnwrap(AgendaBlock.parse(fixture("limits.json"), timeZone: utc))
        XCTAssertEqual(block.events.count, 50)
        XCTAssertEqual(block.events.last?.title, "Event 51")
        XCTAssertEqual(block.events.last?.id, "id51")
        XCTAssertEqual(block.events.first?.id, "id1")
    }

    func testAtLimitIsAcceptedAndOversizeIsNot() throws {
        let body = try fixture("at_limit.json")
        XCTAssertEqual(body.utf8.count, AgendaBlock.maxBytes)
        XCTAssertEqual(AgendaBlock.parse(body, timeZone: utc)?.events.map(\.title), ["Dentist"])
    }

    func testTextFixtureCutsWithoutRetrim() throws {
        let block = try XCTUnwrap(AgendaBlock.parse(fixture("text.json"), timeZone: utc))
        XCTAssertEqual(block.title, String(repeating: "a", count: 79) + " ")
        XCTAssertEqual(block.events.count, 3)
        XCTAssertEqual(block.events[0].title, String(repeating: "t", count: 119) + "\u{1F600}")
        XCTAssertEqual(block.events[0].location?.count, 200)
        XCTAssertEqual(block.events[0].calendar, String(repeating: "c", count: 59) + "d")
        XCTAssertEqual(block.events[1].title, String(repeating: "s", count: 119) + " ")
        XCTAssertEqual(block.events[2].title, "Short")
    }

    func testLenientFixture() throws {
        let block = try XCTUnwrap(AgendaBlock.parse(fixture("lenient.json"), timeZone: utc))
        XCTAssertNil(block.title)
        XCTAssertEqual(block.events.count, 8)
        let byTitle = Dictionary(uniqueKeysWithValues: block.events.map { ($0.title, $0) })
        let beforeStart = try XCTUnwrap(byTitle["End before start"])
        XCTAssertEqual(beforeStart.end, beforeStart.start)
        XCTAssertNil(byTitle["Bad end"]?.end)
        let flags = try XCTUnwrap(byTitle["Flags"])
        XCTAssertFalse(flags.allDay)
        XCTAssertNil(flags.location); XCTAssertNil(flags.calendar); XCTAssertNil(flags.color)
        XCTAssertEqual(byTitle["Color"]?.color, "#ABCDEF")
        XCTAssertNil(byTitle["Padded color"]?.color)
        XCTAssertNil(byTitle["Empty id"]?.id)
        XCTAssertEqual(byTitle["Empty id"]?.end, CalendarBlockDates.parse("2026-10-03T11:30:00.900Z"))
        XCTAssertNil(byTitle["Typed"]?.id)
        XCTAssertEqual(byTitle["Typed"]?.start, CalendarBlockDates.parse("2026-10-03T14:00:00Z"))
    }

    func testDraftFixturesParse() throws {
        for name in ["draft_all_day.json", "draft_no_end.json", "draft_all_day_no_end.json", "draft_utc.json", "draft_dash.json"] {
            XCTAssertEqual(AgendaBlock.parse(try fixture(name), timeZone: tz)?.draft, true, name)
        }
    }
}

/// Minimal JSON value for table-driven fixtures.
private enum JSONValue: Decodable {
    case string(String), number(Double), bool(Bool), null
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else { self = .string(try c.decode(String.self)) }
    }
}
