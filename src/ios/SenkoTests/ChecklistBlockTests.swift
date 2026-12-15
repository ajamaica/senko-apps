import XCTest
@testable import Senko

final class ChecklistBlockTests: XCTestCase {
    private let tz = TimeZone(secondsFromGMT: -21_600)!

    private func fixture(_ name: String) throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("shared/blocks/checklist/fixtures/\(name)")
        return try String(contentsOf: url, encoding: .utf8)
    }

    func testParsesRemindersBlockAndDropsInvalidItems() throws {
        let block = try XCTUnwrap(ChecklistBlock.parse(fixture("valid.json"), timeZone: tz))
        XCTAssertEqual(block.title, "Groceries")
        XCTAssertEqual(block.source, "apple-reminders")
        XCTAssertEqual(block.list, "Groceries")
        XCTAssertEqual(block.items.map(\.title), ["Milk", "Eggs", "Numeric id", "Bread", "Bad due"])
        XCTAssertEqual(block.items.map(\.id), ["x-apple-reminder://1", "x-apple-reminder://2", nil, nil, nil])
        XCTAssertEqual(block.items.map(\.done), [false, true, false, false, false])
        XCTAssertEqual(block.items[0].due, CalendarBlockDates.parse("2026-10-02T15:00:00Z"))
        XCTAssertNil(block.items[4].due)
        XCTAssertTrue(block.isRemindersBacked)
        XCTAssertTrue(block.isRemote(0))
        XCTAssertFalse(block.isRemote(2))
        XCTAssertFalse(block.isRemote(99))
    }

    func testModelAuthoredBlockIsLocal() throws {
        let block = try XCTUnwrap(ChecklistBlock.parse(fixture("local.json"), timeZone: tz))
        XCTAssertNil(block.source)
        XCTAssertEqual(block.items.map(\.done), [false, true, false])
        XCTAssertFalse(block.isRemindersBacked)
        let unknown = try XCTUnwrap(ChecklistBlock.parse(fixture("unknown_source.json"), timeZone: tz))
        XCTAssertNil(unknown.source)
        XCTAssertFalse(unknown.isRemote(0))
    }

    func testInvalidBlocksFallBackToCode() throws {
        for name in ["empty_items.json", "future_version.json", "malformed.json", "partial.txt", "oversize.json"] {
            XCTAssertNil(ChecklistBlock.parse(try fixture(name), timeZone: tz), name)
        }
    }

    func testTruncatesTitles() throws {
        let long = String(repeating: "a", count: 300)
        let block = try XCTUnwrap(ChecklistBlock.parse(#"{"title":"\#(long)","items":[{"title":"\#(long)"}]}"#))
        XCTAssertEqual(block.title?.count, ChecklistBlock.maxBlockTitle)
        XCTAssertEqual(block.items[0].title.count, ChecklistBlock.maxTitle)
    }

    func testFencedMarkdownRoundTrips() throws {
        let block = try XCTUnwrap(ChecklistBlock.parse(fixture("valid.json"), timeZone: tz))
        let md = block.fencedMarkdown(timeZone: tz)
        XCTAssertTrue(md.hasPrefix("```checklist\n"))
        let body = String(md.dropFirst("```checklist\n".count).dropLast("\n```".count))
        XCTAssertEqual(ChecklistBlock.parse(body, timeZone: tz), block)
    }

    func testFittingDropsBlankItemsAndCaps() throws {
        let items = [ChecklistItem(id: "", title: "  ", done: false, due: nil)]
            + (0..<60).map { ChecklistItem(id: "r\($0)", title: "Item \($0)", done: false, due: nil) }
        let block = try XCTUnwrap(ChecklistBlock.fitting(items, title: "", source: ChecklistBlock.remindersSource, list: "Home"))
        XCTAssertNil(block.title)
        XCTAssertEqual(block.list, "Home")
        XCTAssertEqual(block.items.count, 50)  // blank dropped first, then capped at 50
        XCTAssertEqual(block.items.last?.title, "Item 49")
        XCTAssertNil(ChecklistBlock.fitting([], title: nil, source: nil, list: nil))
    }

    private let utc = TimeZone(secondsFromGMT: 0)!

    func testTopLevelFixture() throws {
        struct Cases: Decodable { var cases: [[Cell]] }
        struct Cell: Decodable {
            var text: String?; var flag: Bool?
            init(from d: Decoder) throws {
                let c = try d.singleValueContainer()
                flag = try? c.decode(Bool.self); text = try? c.decode(String.self)
            }
        }
        let cases = try JSONDecoder().decode(Cases.self, from: Data(fixture("top_level.json").utf8)).cases
        XCTAssertFalse(cases.isEmpty)
        for c in cases {
            XCTAssertEqual(ChecklistBlock.parse(c[0].text ?? "", timeZone: utc) != nil, c[1].flag, c[0].text ?? "")
        }
    }

    func testLimitsFilterBeforeCapping() throws {
        let block = try XCTUnwrap(ChecklistBlock.parse(fixture("limits.json"), timeZone: utc))
        XCTAssertEqual(block.items.count, 50)
        XCTAssertEqual(block.items.last?.title, "Item 52")
        XCTAssertEqual(block.items.last?.id, "r52")
        XCTAssertEqual(block.source, ChecklistBlock.remindersSource)
    }

    func testAtLimitIsAcceptedAndOversizeIsNot() throws {
        let body = try fixture("at_limit.json")
        XCTAssertEqual(body.utf8.count, ChecklistBlock.maxBytes)
        XCTAssertEqual(ChecklistBlock.parse(body, timeZone: utc)?.items.map(\.title), ["Milk"])
        XCTAssertGreaterThan(try fixture("oversize.json").utf8.count, ChecklistBlock.maxBytes)
    }

    func testTextFixtureCutsWithoutRetrim() throws {
        let block = try XCTUnwrap(ChecklistBlock.parse(fixture("text.json"), timeZone: utc))
        XCTAssertEqual(block.title, String(repeating: "a", count: 79) + " ")
        XCTAssertEqual(block.list, String(repeating: "l", count: 80))
        XCTAssertEqual(block.items.map(\.title), [String(repeating: "t", count: 119) + "\u{1F600}",
                                                  String(repeating: "s", count: 119) + " ", "Short"])
    }

    func testLenientFixture() throws {
        let block = try XCTUnwrap(ChecklistBlock.parse(fixture("lenient.json"), timeZone: utc))
        XCTAssertNil(block.title); XCTAssertNil(block.source); XCTAssertNil(block.list)
        XCTAssertEqual(block.items.count, 7)
        let byTitle = Dictionary(grouping: block.items, by: \.title)
        XCTAssertEqual(byTitle["Dup"]?.count, 2)
        let empty = try XCTUnwrap(byTitle["Empty id"]?.first)
        XCTAssertNil(empty.id); XCTAssertFalse(empty.done)
        XCTAssertEqual(empty.due, CalendarBlockDates.parse("2026-10-02T00:00:00Z"))
        XCTAssertTrue(empty.dueDateOnly)
        let local = try XCTUnwrap(byTitle["Local due"]?.first)
        XCTAssertEqual(local.id, "a"); XCTAssertFalse(local.done); XCTAssertFalse(local.dueDateOnly)
        XCTAssertNil(byTitle["Null done"]?.first?.due)
        XCTAssertEqual(byTitle["Offset due"]?.first?.due, CalendarBlockDates.parse("2026-10-01T15:00:00Z"))
        XCTAssertTrue(try XCTUnwrap(byTitle["Offset due"]?.first).done)
        XCTAssertNil(byTitle["Padded"]?.first?.due)
    }

    func testDateOnlyDueSurvivesRoundTrip() throws {
        let block = try XCTUnwrap(ChecklistBlock.parse(#"{"items":[{"title":"A","due":"2026-10-02"}]}"#, timeZone: tz))
        XCTAssertTrue(block.items[0].dueDateOnly)
        XCTAssertEqual(ChecklistBlock.parse(block.body(timeZone: tz), timeZone: tz), block)
    }
}
