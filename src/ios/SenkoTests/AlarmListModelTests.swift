import XCTest
@testable import Senko

/// A system alarm store whose answers the test releases one at a time.
@MainActor
private final class FakeAlarms {
    var listCalls = 0
    var cancelled: [String] = []
    var refused: Set<String> = []
    var holdCancels = false
    private var lists: [CheckedContinuation<[AlarmItem], Error>] = []
    private var cancels: [CheckedContinuation<Void, Never>] = []

    nonisolated var service: AlarmService {
        AlarmService(list: { try await self.list() }, cancel: { try await self.cancel($0) })
    }

    private func list() async throws -> [AlarmItem] {
        listCalls += 1
        return try await withCheckedThrowingContinuation { lists.append($0) }
    }

    private func cancel(_ id: String) async throws {
        cancelled.append(id)
        if holdCancels { await withCheckedContinuation { cancels.append($0) } }
        if refused.contains(id) { throw URLError(.cancelled) }
    }

    /// Service calls reach this class through the thread pool, so yielding alone isn't enough.
    func settle() async {
        try? await Task.sleep(for: .milliseconds(20))
        for _ in 0..<30 { await Task.yield() }
    }

    func answerList(_ ids: [String]) async {
        await settle()
        lists.removeFirst().resume(returning: ids.map(alarm))
        await settle()
    }

    func failList(_ message: String) async {
        await settle()
        lists.removeFirst().resume(throwing: NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: message]))
        await settle()
    }

    func releaseCancels() async {
        holdCancels = false
        await settle()
        while !cancels.isEmpty { cancels.removeFirst().resume() }
        await settle()
    }

    func alarm(_ id: String) -> AlarmItem { AlarmItem(dict: ["id": id, "countdown_seconds": 60]) }
}

@MainActor
final class AlarmListModelTests: XCTestCase {
    private let system = FakeAlarms()
    private lazy var model = AlarmListViewModel(service: system.service)

    private func showing(_ ids: [String]) {
        model.alarms = ids.map(system.alarm)
    }

    private var shown: [String] { model.alarms.map(\.id) }

    func testLoadShowsTheList() async {
        model.load()
        XCTAssertTrue(model.isLoading)
        await system.answerList(["a", "b"])
        XCTAssertFalse(model.isLoading)
        XCTAssertEqual(shown, ["a", "b"])
    }

    func testAnOlderListNeverReplacesANewerOne() async {
        model.load()
        await system.settle()
        model.load()
        await system.answerList(["stale"])
        XCTAssertTrue(model.isLoading, "the newer load is still running")
        XCTAssertTrue(shown.isEmpty)
        await system.answerList(["fresh"])
        XCTAssertFalse(model.isLoading)
        XCTAssertEqual(shown, ["fresh"])
    }

    func testAListThatStartedBeforeADeleteIsDroppedAndReadAgain() async {
        showing(["a", "b"])
        model.load()
        await system.settle()
        model.delete(id: "a")
        XCTAssertEqual(shown, ["b"])
        XCTAssertFalse(model.isLoading, "the dropped load must not leave the spinner running")
        await system.answerList(["a", "b"])
        XCTAssertEqual(shown, ["b"], "a deleted alarm doesn't come back from an in-flight read")
        XCTAssertEqual(system.listCalls, 2, "what the dropped read would have shown is read again")
        await system.answerList(["b", "new"])
        XCTAssertEqual(shown, ["b", "new"])
    }

    func testAListThatOverlapsACancelCannotBringTheAlarmBack() async {
        showing(["a", "b"])
        system.holdCancels = true
        model.delete(id: "a")
        await system.settle()
        model.load()
        await system.answerList(["a", "b"])
        XCTAssertEqual(shown, ["b"])
        await system.releaseCancels()
        XCTAssertEqual(shown, ["b"])
    }

    func testAListStillRunningWhenACancelEndsIsReadAgain() async {
        showing(["a", "b"])
        system.holdCancels = true
        model.delete(id: "a")
        await system.settle()
        model.load()
        await system.settle()
        await system.releaseCancels()
        await system.answerList(["a", "b"])
        XCTAssertEqual(shown, ["b"], "this list began before the cancel ended, so it can't be used")
        XCTAssertEqual(system.listCalls, 2)
        await system.answerList(["b"])
        XCTAssertEqual(shown, ["b"])
    }

    func testSuccessfulDeleteDoesNotReload() async {
        showing(["a", "b"])
        model.delete(id: "a")
        await system.settle()
        XCTAssertEqual(system.cancelled, ["a"])
        XCTAssertEqual(system.listCalls, 0)
        XCTAssertEqual(model.failedCancelCount, 0)
    }

    func testFailedCancelReloadsAndReports() async {
        showing(["a", "b"])
        system.refused = ["a"]
        model.delete(id: "a")
        XCTAssertEqual(shown, ["b"], "removed optimistically")
        await system.answerList(["a", "b"])
        XCTAssertEqual(shown, ["a", "b"], "the alarm that can still ring is back on screen")
        XCTAssertEqual(model.failedCancelCount, 1)
    }

    func testDeletingAnAlarmThatIsNotShownDoesNothing() async {
        showing(["a"])
        model.delete(id: "gone")
        await system.settle()
        XCTAssertTrue(system.cancelled.isEmpty)
    }

    func testClearAllCancelsEachListedIdOnceAndReloadsOnce() async {
        showing(["a", "b", "b", "c"])
        model.clearAll()
        XCTAssertTrue(shown.isEmpty)
        await system.settle()
        XCTAssertEqual(system.cancelled, ["a", "b", "c"])
        XCTAssertEqual(system.listCalls, 1, "once, after the last completion")
        await system.answerList(["set-by-the-agent-just-now"])
        XCTAssertEqual(shown, ["set-by-the-agent-just-now"], "an alarm that wasn't listed isn't lost")
    }

    func testClearAllKeepsGoingPastAFailureAndReportsIt() async {
        showing(["a", "b", "c"])
        system.refused = ["a", "b"]
        model.clearAll()
        await system.answerList(["a", "b"])
        XCTAssertEqual(system.cancelled, ["a", "b", "c"])
        XCTAssertEqual(system.listCalls, 1)
        XCTAssertEqual(shown, ["a", "b"])
        XCTAssertEqual(model.failedCancelCount, 2)
    }

    func testClearAllOnAnEmptyListDoesNothing() async {
        model.clearAll()
        await system.settle()
        XCTAssertEqual(system.listCalls, 0)
    }

    func testOverlappingDeletesReloadOnceAfterTheLastOne() async {
        showing(["a", "b", "c"])
        system.holdCancels = true
        system.refused = ["a"]
        model.delete(id: "a")
        await system.settle()
        model.delete(id: "b")
        await system.settle()
        XCTAssertEqual(system.listCalls, 0)
        await system.releaseCancels()
        XCTAssertEqual(system.listCalls, 1)
        await system.answerList(["a", "c"])
        XCTAssertEqual(shown, ["a", "c"])
    }

    func testClosingTheScreenDoesNotStopAClear() async {
        let system = FakeAlarms()
        system.holdCancels = true
        var model: AlarmListViewModel? = AlarmListViewModel(service: system.service)
        model?.alarms = ["a", "b"].map(system.alarm)
        model?.clearAll()
        await system.settle()
        model = nil
        await system.releaseCancels()
        XCTAssertEqual(system.cancelled, ["a", "b"])
    }

    func testFailedLoadShowsTheErrorAndNoStaleRows() async {
        showing(["a"])
        model.load()
        await system.failList("Alarms are unavailable")
        XCTAssertEqual(model.loadError, "Alarms are unavailable")
        XCTAssertTrue(shown.isEmpty)
        XCTAssertTrue(model.groupedByWeek.isEmpty)

        model.load()
        XCTAssertNil(model.loadError, "retry clears it, so the spinner shows")
        await system.answerList(["a"])
        XCTAssertEqual(shown, ["a"])
    }

    func testSectionsComeFromThePureFunctionOnce() {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        var clockReads = 0
        let model = AlarmListViewModel(service: system.service, calendar: { .current }, clock: {
            clockReads += 1
            return date
        })
        XCTAssertTrue(model.groupedByWeek.isEmpty)
        XCTAssertEqual(clockReads, 1)
    }
}

final class AlarmSectionTests: XCTestCase {
    private func calendar(firstWeekday: Int = 1, zone: String = "America/New_York") -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        calendar.firstWeekday = firstWeekday
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 9, _ calendar: Calendar) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func item(_ id: String, _ date: Date) -> AlarmItem {
        let formatter = ISO8601DateFormatter()
        return AlarmItem(dict: ["id": id, "schedule_type": "fixed", "fire_date": formatter.string(from: date)])
    }

    private func titles(_ cal: Calendar, now: Date, _ dates: [Date]) -> [String] {
        AlarmSection.build(dates.enumerated().map { item("\($0.offset)", $0.element) }, now: now, calendar: cal)
            .map(\.title)
    }

    func testWeeksAcrossAYearBoundary() {
        let cal = calendar()
        let now = date(2026, 12, 30, 12, cal)
        XCTAssertEqual(titles(cal, now: now, [date(2027, 1, 2, 9, cal), date(2027, 1, 5, 9, cal), date(2027, 1, 12, 9, cal)]),
                       ["This Week", "Next Week", "1/10 – 1/16"])
        let earlier = date(2026, 12, 1, 12, cal)
        XCTAssertEqual(titles(cal, now: earlier, [date(2026, 12, 30, 9, cal)]), ["12/27 – 1/2"])
    }

    func testWeeksAcrossDaylightSavingChanges() {
        let cal = calendar()
        XCTAssertEqual(titles(cal, now: date(2026, 3, 6, 12, cal), [date(2026, 3, 7, 23, cal), date(2026, 3, 8, 1, cal), date(2026, 3, 9, 9, cal)]),
                       ["This Week", "Next Week"], "the spring change falls on the week's first day")
        XCTAssertEqual(titles(cal, now: date(2026, 10, 30, 12, cal), [date(2026, 11, 1, 1, cal), date(2026, 11, 7, 23, cal)]),
                       ["Next Week"], "the 25-hour autumn Sunday stays in one week")
        XCTAssertEqual(titles(cal, now: date(2026, 10, 1, 12, cal), [date(2026, 11, 7, 23, cal)]), ["11/1 – 11/7"])
    }

    func testAZoneWithNoMidnightOnTheChangeDay() {
        // Havana skips midnight when its clocks go forward, on a Sunday.
        let cal = calendar(zone: "America/Havana")
        let now = date(2026, 3, 6, 12, cal)
        XCTAssertEqual(titles(cal, now: now, [date(2026, 3, 8, 9, cal)]), ["Next Week"])
    }

    func testWeekFollowsTheCalendarsFirstDay() {
        let monday = calendar(firstWeekday: 2)
        XCTAssertEqual(titles(monday, now: date(2026, 11, 7, 12, monday), [date(2026, 11, 8, 9, monday), date(2026, 11, 9, 9, monday)]),
                       ["This Week", "Next Week"])
        let sunday = calendar(firstWeekday: 1)
        XCTAssertEqual(titles(sunday, now: date(2026, 11, 7, 12, sunday), [date(2026, 11, 8, 9, sunday)]), ["Next Week"])
    }

    func testPastWeeksSortFirstAndItemsSortByDate() {
        let cal = calendar()
        let now = date(2026, 11, 4, 12, cal)
        let late = item("late", date(2026, 11, 6, 9, cal))
        let early = item("early", date(2026, 11, 5, 9, cal))
        let past = item("past", date(2026, 10, 20, 9, cal))
        let timer = AlarmItem(dict: ["id": "timer", "countdown_seconds": 5])
        let daily = AlarmItem(dict: ["id": "daily", "schedule_type": "relative"])
        let sections = AlarmSection.build([late, timer, past, early, daily], now: now, calendar: cal)
        XCTAssertEqual(sections.map { $0.alarms.map(\.id) }, [["timer", "daily"], ["past"], ["early", "late"]])
        XCTAssertEqual(sections.map(\.title), ["Repeating & Timers", "10/18 – 10/24", "This Week"])
    }

    func testEmptyInputGivesNoSections() {
        XCTAssertTrue(AlarmSection.build([], now: Date(), calendar: calendar()).isEmpty)
    }

    func testIdsAreStableAcrossBuildsAndUniqueWhenDatesRepeatInALaterYear() {
        let cal = calendar()
        let now = date(2026, 1, 15, 12, cal)
        // 2026-11-01 and 2037-11-01 are both Sundays: same "M/d – M/d" title, eleven years apart.
        let items = [item("a", date(2026, 11, 3, 9, cal)), item("b", date(2037, 11, 3, 9, cal))]
        let sections = AlarmSection.build(items, now: now, calendar: cal)
        XCTAssertEqual(sections.map(\.title), ["11/1 – 11/7", "11/1 – 11/7"])
        XCTAssertEqual(Set(sections.map(\.id)).count, 2)
        let later = cal.date(byAdding: .hour, value: 2, to: now)!
        XCTAssertEqual(sections.map(\.id), AlarmSection.build(items, now: later, calendar: cal).map(\.id))
    }

    func testDayTokensUseTheCalendarsWeekdaySymbols() {
        let symbols = Calendar.current.shortWeekdaySymbols
        let item = AlarmItem(dict: ["schedule_type": "relative", "repeat_days": ["Tue", "Thu"]])
        XCTAssertEqual(item.weekdayLabel, "\(symbols[2]), \(symbols[4])")
        XCTAssertEqual(AlarmItem(dict: ["schedule_type": "relative", "repeat_days": ["Moonday"]]).weekdayLabel, "Moonday",
                       "an unknown token shows as it came")
    }

    func testMalformedRowsDoNotCrash() {
        let item = AlarmItem(dict: ["id": 5, "label": NSNull(), "fire_date": 12, "countdown_seconds": "soon",
                                    "repeat_days": "Mon", "state": 3, "schedule_type": 1])
        XCTAssertNotNil(UUID(uuidString: item.id))
        XCTAssertEqual(item.label, "")
        XCTAssertNil(item.fireDate)
        XCTAssertNil(item.countdownSeconds)
        XCTAssertEqual(item.scheduleType, "fixed")
        XCTAssertEqual(item.state, "unknown")
        XCTAssertEqual(item.repeatDays, [])
        XCTAssertEqual(AlarmItem(dict: ["countdown_seconds": Int.max]).displayTime.isEmpty, false)
        XCTAssertEqual(AlarmItem(dict: ["countdown_seconds": Int.min]).displayTime, "0:00")
        XCTAssertEqual(AlarmItem(dict: ["countdown_seconds": 0]).displayTime, "00:00")
    }
}
