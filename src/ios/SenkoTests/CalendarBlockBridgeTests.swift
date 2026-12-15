import CoreGraphics
import XCTest
@testable import Senko

final class CalendarBlockBridgeTests: XCTestCase {
    private let tz = TimeZone(secondsFromGMT: -21_600)!

    private func strip(_ md: String, _ lang: String) -> String {
        String(md.dropFirst("```\(lang)\n".count).dropLast("\n```".count))
    }

    /// Shaped like `CalendarTool.eventDict`.
    private let eventDicts: [NSDictionary] = [
        ["id": "E1", "title": "Dentist", "start": "2026-10-01T15:00:00-06:00", "end": "2026-10-01T16:00:00-06:00",
         "location": "Av. Reforma 222", "calendar": "Personal", "is_all_day": false, "calendar_color": "#3B82F6"],
        ["id": "E2", "title": "Holiday", "start": "2026-10-02T00:00:00-06:00", "end": "2026-10-02T23:59:59-06:00",
         "location": NSNull(), "calendar": "Holidays", "is_all_day": true, "calendar_color": NSNull()],
        ["id": "E3", "title": "Broken", "start": NSNull(), "end": NSNull(), "calendar": "", "is_all_day": false],
        ["id": "E4", "title": "", "start": "2026-10-01T10:00:00-06:00", "end": NSNull(), "calendar": "", "is_all_day": false],
    ]

    func testAgendaEventsNormalizeEventDicts() {
        let events = CalendarBlockBridge.agendaEvents(from: eventDicts, draft: false, timeZone: tz)
        XCTAssertEqual(events.map(\.id), ["E1", "E2"])
        XCTAssertEqual(events[0].location, "Av. Reforma 222")
        XCTAssertEqual(events[0].color, "#3B82F6")
        XCTAssertNil(events[1].location)
        XCTAssertNil(events[1].color)
        XCTAssertTrue(events[1].allDay)
        // All-day: local midnights of the first and last day.
        XCTAssertEqual(events[1].start, CalendarBlockDates.parse("2026-10-02T00:00:00-06:00"))
        XCTAssertEqual(events[1].end, CalendarBlockDates.parse("2026-10-02T00:00:00-06:00"))
    }

    func testDraftDropsIds() {
        let events = CalendarBlockBridge.agendaEvents(from: [eventDicts[0]], draft: true, timeZone: tz)
        XCTAssertEqual(events.count, 1)
        XCTAssertNil(events[0].id)
    }

    func testAgendaBlockStringParses() throws {
        let md = CalendarBlockBridge.agendaBlock(forEvents: eventDicts, draft: false)
        XCTAssertTrue(md.hasPrefix("```agenda\n"))
        let block = try XCTUnwrap(AgendaBlock.parse(strip(md, "agenda")))
        XCTAssertEqual(block.events.map(\.title), ["Dentist", "Holiday"])
        XCTAssertFalse(block.draft)
        let draftMd = CalendarBlockBridge.agendaBlock(forEvents: [eventDicts[0]], draft: true)
        let draft = try XCTUnwrap(AgendaBlock.parse(strip(draftMd, "agenda")))
        XCTAssertTrue(draft.draft)
        XCTAssertNil(draft.events[0].id)
    }

    func testEmptyListStillEmitsAgendaButEmptyDraftDoesNot() throws {
        let md = CalendarBlockBridge.agendaBlock(forEvents: [], draft: false)
        XCTAssertEqual(try XCTUnwrap(AgendaBlock.parse(strip(md, "agenda"))).events, [])
        XCTAssertEqual(CalendarBlockBridge.agendaBlock(forEvents: [], draft: true), "")
    }

    func testHexColor() {
        XCTAssertEqual(CalendarBlockBridge.hexColor(CGColor(srgbRed: 59 / 255, green: 130 / 255, blue: 246 / 255, alpha: 1)), "#3B82F6")
        XCTAssertNil(CalendarBlockBridge.hexColor(nil))
    }

    func testChecklistFromReminders() throws {
        let reminders: [NSDictionary] = [
            ["id": "R1", "title": "Milk", "completed": false, "list": "Groceries", "due": "2026-10-02T09:00:00-06:00"],
            ["id": "R2", "title": "Eggs", "completed": true, "list": "Groceries"],
            ["id": "R3", "title": " ", "completed": false, "list": "Groceries"],
        ]
        let block = try XCTUnwrap(CalendarBlockBridge.checklist(from: reminders, list: nil, timeZone: tz))
        XCTAssertEqual(block.source, "apple-reminders")
        XCTAssertEqual(block.list, "Groceries")
        XCTAssertEqual(block.title, "Groceries")
        XCTAssertEqual(block.items.map(\.id), ["R1", "R2"])
        XCTAssertEqual(block.items.map(\.done), [false, true])
        XCTAssertEqual(block.items[0].due, CalendarBlockDates.parse("2026-10-02T15:00:00Z"))
    }

    func testChecklistFromMixedListsHasNoTitle() throws {
        let reminders: [NSDictionary] = [
            ["id": "R1", "title": "Milk", "completed": false, "list": "Groceries"],
            ["id": "R2", "title": "Call", "completed": false, "list": "Work"],
        ]
        let block = try XCTUnwrap(CalendarBlockBridge.checklist(from: reminders, list: nil, timeZone: tz))
        XCTAssertNil(block.list)
        XCTAssertNil(block.title)
        XCTAssertEqual(CalendarBlockBridge.checklist(from: reminders, list: "Work", timeZone: tz)?.title, "Work")
        XCTAssertEqual(CalendarBlockBridge.checklistBlock(forReminders: [], list: nil), "")
        let md = CalendarBlockBridge.checklistBlock(forReminders: reminders, list: nil)
        XCTAssertEqual(ChecklistBlock.parse(strip(md, "checklist"))?.items.count, 2)
    }

    func testAllDayRangeIsInclusiveOfLastDay() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        let first = CalendarBlockDates.parse("2026-10-05T15:30:00-06:00")!
        let last = CalendarBlockDates.parse("2026-10-06T08:00:00-06:00")!
        let range = CalendarBlockBridge.allDayRange(firstDay: first, lastDay: last, calendar: cal)
        XCTAssertEqual(range.start, CalendarBlockDates.parse("2026-10-05T00:00:00-06:00"))
        XCTAssertEqual(range.end, CalendarBlockDates.parse("2026-10-06T23:59:59-06:00"))
        let single = CalendarBlockBridge.allDayRange(firstDay: first, lastDay: first, calendar: cal)
        XCTAssertEqual(single.end, CalendarBlockDates.parse("2026-10-05T23:59:59-06:00"))
    }

    func testAllDayRangeAcrossDSTChangeEndsAtLastSecondOfLastDay() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        let day = CalendarBlockDates.parse("2026-11-01T12:00:00Z")! // fall-back day (25 h)
        let range = CalendarBlockBridge.allDayRange(firstDay: day, lastDay: day, calendar: cal)
        XCTAssertEqual(range.start, CalendarBlockDates.parse("2026-11-01T00:00:00-04:00"))
        XCTAssertEqual(range.end, CalendarBlockDates.parse("2026-11-01T23:59:59-05:00"))
    }

    func testAllDayRangeAcrossYearEnd() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        // Date-only values are local days: parse them in the calendar's zone, not the host's.
        let range = CalendarBlockBridge.allDayRange(firstDay: CalendarBlockDates.parse("2026-12-31", timeZone: tz)!,
                                                    lastDay: CalendarBlockDates.parse("2027-01-01", timeZone: tz)!, calendar: cal)
        XCTAssertEqual(range.start, CalendarBlockDates.parse("2026-12-31T00:00:00-06:00"))
        XCTAssertEqual(range.end, CalendarBlockDates.parse("2027-01-01T23:59:59-06:00"))
    }

    func testDateOnlyReminderDueSerializesAsDay() throws {
        let reminders: [NSDictionary] = [
            ["id": "R1", "title": "Pay rent", "completed": false, "list": "Home",
             "due": "2026-10-02T00:00:00-06:00", "due_date_only": true],
            ["id": "R2", "title": "Call", "completed": false, "list": "Home", "due": "2026-10-02T09:00:00-06:00"],
        ]
        let block = try XCTUnwrap(CalendarBlockBridge.checklist(from: reminders, list: nil, timeZone: tz))
        XCTAssertTrue(block.items[0].dueDateOnly)
        XCTAssertFalse(block.items[1].dueDateOnly)
        let body = block.body(timeZone: tz)
        XCTAssertTrue(body.contains("\"due\":\"2026-10-02\""), body)
        XCTAssertTrue(body.contains("\"due\":\"2026-10-02T09:00:00-06:00\""), body)
    }

    func testDraftBlockOmissionReason() {
        XCTAssertNil(CalendarBlockBridge.draftBlockOmissionReason(withRecurrence: false, alarm: false, notes: false))
        for flags in [(true, false, false), (false, true, false), (false, false, true)] {
            let reason = CalendarBlockBridge.draftBlockOmissionReason(withRecurrence: flags.0, alarm: flags.1, notes: flags.2)
            XCTAssertTrue(reason?.contains("agenda_block omitted") == true)
        }
    }
}
