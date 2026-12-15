import XCTest
@testable import Senko

@MainActor
final class AgendaCardModelTests: XCTestCase {
    private let tz = TimeZone(secondsFromGMT: -21_600)!
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = tz
        return c
    }

    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() {
        suite = "AgendaCardModelTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    /// A fresh store over the same defaults, like the app after the chat is reopened.
    private func makeStore() -> AgendaAddedStore { AgendaAddedStore(defaults: defaults, key: "added") }

    private func makeModel(body: String = "draft") -> AgendaCardModel { AgendaCardModel(body: body, store: makeStore()) }

    private func event(_ start: String, end: String? = nil, allDay: Bool = false) -> AgendaEvent {
        AgendaEvent(id: nil, title: "Lunch", start: CalendarBlockDates.parse(start)!, end: end.flatMap { CalendarBlockDates.parse($0) },
                    allDay: allDay, location: nil, calendar: nil, color: nil)
    }

    func testAddRunsCreateWithDisplayedFieldsAndKeepsId() async {
        let model = makeModel()
        var calls: [(String, [String])] = []
        await model.add(event("2026-10-03T13:00:00-06:00"), timeZone: tz) { command, args in
            calls.append((command, args))
            return (output: #"{"ok":true,"data":{"id":"E1"}}"#, exitCode: 0)
        }
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls[0].0, "apple-calendar")
        XCTAssertEqual(calls[0].1, ["create", "--title", "Lunch", "--start", "2026-10-03T13:00:00-06:00",
                                    "--end", "2026-10-03T14:00:00-06:00"])
        XCTAssertTrue(model.added)
        XCTAssertEqual(model.addedId, "E1")
    }

    func testFailedAddStaysAddableAndAddRunsOnlyOnceAfterSuccess() async {
        let model = makeModel()
        await model.add(event("2026-10-03T13:00:00-06:00"), timeZone: tz) { _, _ in nil }
        XCTAssertFalse(model.added)
        var runs = 0
        let ok: (String, [String]) async -> (output: String, exitCode: Int)? = { _, _ in runs += 1; return (output: "{}", exitCode: 0) }
        await model.add(event("2026-10-03T13:00:00-06:00"), timeZone: tz, run: ok)
        await model.add(event("2026-10-03T13:00:00-06:00"), timeZone: tz, run: ok)
        XCTAssertEqual(runs, 1)
        XCTAssertTrue(model.added)
        XCTAssertNil(model.addedId)
    }

    func testAddedStateSurvivesANewModelAndStore() async {
        let model = makeModel(body: "A")
        await model.add(event("2026-10-03T13:00:00-06:00"), timeZone: tz) { _, _ in
            (output: #"{"ok":true,"data":{"id":"E1"}}"#, exitCode: 0)
        }
        let reopened = makeModel(body: "A")
        XCTAssertTrue(reopened.added)
        XCTAssertEqual(reopened.addedId, "E1")
        var runs = 0
        await reopened.add(event("2026-10-03T13:00:00-06:00"), timeZone: tz) { _, _ in runs += 1; return (output: "{}", exitCode: 0) }
        XCTAssertEqual(runs, 0)
    }

    func testAddedWithoutIdPersistsAndBodiesAreIndependent() async {
        await makeModel(body: "A").add(event("2026-10-03T13:00:00-06:00"), timeZone: tz) { _, _ in (output: "{}", exitCode: 0) }
        await makeModel(body: "B").add(event("2026-10-03T13:00:00-06:00"), timeZone: tz) { _, _ in nil }
        let a = makeModel(body: "A"), b = makeModel(body: "B"), c = makeModel(body: "C")
        XCTAssertTrue(a.added)
        XCTAssertNil(a.addedId)
        XCTAssertFalse(b.added)
        XCTAssertFalse(c.added)
    }

    func testAddedStoreKeepsAtMostMaxBlocksDroppingTheOldest() {
        var clock: TimeInterval = 0
        let store = AgendaAddedStore(defaults: defaults, key: "lru", now: { clock += 1; return Date(timeIntervalSince1970: clock) })
        for i in 0...AgendaAddedStore.maxBlocks { store.setAdded(id: "\(i)", forBody: "body \(i)") }
        XCTAssertNil(store.added(forBody: "body 0"))
        XCTAssertEqual(store.added(forBody: "body 1")?.id, "1")
        XCTAssertEqual(store.added(forBody: "body \(AgendaAddedStore.maxBlocks)")?.id, "\(AgendaAddedStore.maxBlocks)")
    }

    func testHeading() {
        let now = CalendarBlockDates.parse("2026-10-01T09:00:00-06:00")!
        let today = event("2026-10-01T15:00:00-06:00"), tomorrow = event("2026-10-02T10:00:00-06:00")
        XCTAssertEqual(AgendaFormat.heading(AgendaBlock(title: "Work", events: [today], draft: false), now: now, calendar: calendar), "Work")
        XCTAssertEqual(AgendaFormat.heading(AgendaBlock(title: nil, events: [today], draft: false), now: now, calendar: calendar), "Today")
        XCTAssertEqual(AgendaFormat.heading(AgendaBlock(title: nil, events: [today, tomorrow], draft: false), now: now, calendar: calendar),
                       "Today – Tomorrow")
        XCTAssertEqual(AgendaFormat.heading(AgendaBlock(title: nil, events: [], draft: false), now: now, calendar: calendar), "Calendar")
        XCTAssertEqual(AgendaFormat.heading(AgendaBlock(title: nil, events: [today], draft: true), now: now, calendar: calendar), "New event")
        XCTAssertTrue(AgendaFormat.spansDays(AgendaBlock(title: nil, events: [today, tomorrow], draft: false), calendar: calendar))
    }

    func testCardHeights() {
        let one = event("2026-10-01T15:00:00-06:00")
        XCTAssertEqual(AgendaAttachment.cardHeight(for: AgendaBlock(title: nil, events: [], draft: false)), 86)
        XCTAssertEqual(AgendaAttachment.cardHeight(for: AgendaBlock(title: nil, events: Array(repeating: one, count: 3), draft: false)), 174)
        XCTAssertEqual(AgendaAttachment.cardHeight(for: AgendaBlock(title: nil, events: Array(repeating: one, count: 20), draft: false)), 422)
        XCTAssertEqual(AgendaAttachment.cardHeight(for: AgendaBlock(title: nil, events: [one], draft: true)), 186)
    }
}
