import XCTest
@testable import Senko

/// Black-box pins for the alarm list (BI spec §8): the dictionary contract the
/// alarm tool returns, the row text and the week sections.
@MainActor
final class AlarmListCharacterizationTests: XCTestCase {
    /// ISO-8601 for a wall-clock time in the device's zone, so HH:mm is stable.
    private func iso(_ date: Date, fractional: Bool = false) -> String {
        let f = ISO8601DateFormatter()
        f.timeZone = .current
        f.formatOptions = fractional ? [.withInternetDateTime, .withFractionalSeconds] : [.withInternetDateTime]
        return f.string(from: date)
    }

    private func local(daysFromNow: Int, hour: Int, minute: Int) -> Date {
        let cal = Calendar.current
        let day = cal.date(byAdding: .day, value: daysFromNow, to: cal.startOfDay(for: Date()))!
        return cal.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
    }

    func testScheduleTypeInferenceAndDefaults() {
        let timer = AlarmItem(dict: ["countdown_seconds": 90])
        XCTAssertEqual(timer.scheduleType, "timer")
        XCTAssertEqual(timer.state, "unknown")
        XCTAssertEqual(timer.label, "")
        XCTAssertNotNil(UUID(uuidString: timer.id), "missing id becomes a fresh UUID")

        let fixed = AlarmItem(dict: ["id": "a1", "label": "Wake"])
        XCTAssertEqual(fixed.scheduleType, "fixed")
        XCTAssertEqual(fixed.id, "a1")
        XCTAssertEqual(fixed.label, "Wake")
        XCTAssertNil(fixed.fireDate)

        let explicit = AlarmItem(dict: ["schedule_type": "relative", "countdown_seconds": 5, "time": "07:30",
                                        "state": "scheduled", "repeat_days": ["Mon"]])
        XCTAssertEqual(explicit.scheduleType, "relative", "an explicit type wins over inference")
        XCTAssertEqual(explicit.relativeTime, "07:30")
        XCTAssertEqual(explicit.state, "scheduled")
        XCTAssertEqual(explicit.repeatDays, ["Mon"])
    }

    func testFireDateAcceptsBothIsoForms() {
        let date = local(daysFromNow: 1, hour: 6, minute: 45)
        for fractional in [false, true] {
            let item = AlarmItem(dict: ["schedule_type": "fixed", "fire_date": iso(date, fractional: fractional)])
            XCTAssertEqual(item.fireDate?.timeIntervalSince1970 ?? 0, date.timeIntervalSince1970, accuracy: 0.001)
            XCTAssertEqual(item.displayTime, "06:45")
        }
        XCTAssertNil(AlarmItem(dict: ["fire_date": "tomorrow"]).fireDate)
    }

    func testDisplayTimeSubtitleAndWeekdayLabels() {
        XCTAssertEqual(AlarmItem(dict: ["schedule_type": "fixed"]).displayTime, "--:--")
        XCTAssertEqual(AlarmItem(dict: ["schedule_type": "fixed"]).subtitle, "")
        XCTAssertEqual(AlarmItem(dict: ["schedule_type": "relative"]).displayTime, "--:--")
        XCTAssertEqual(AlarmItem(dict: ["schedule_type": "relative", "time": "21:05"]).displayTime, "21:05")
        XCTAssertEqual(AlarmItem(dict: ["schedule_type": "relative"]).subtitle, "Daily")
        XCTAssertEqual(AlarmItem(dict: ["countdown_seconds": 3725]).displayTime, "1:02:05")
        XCTAssertEqual(AlarmItem(dict: ["countdown_seconds": 65]).displayTime, "01:05")
        XCTAssertEqual(AlarmItem(dict: ["countdown_seconds": -4]).displayTime, "0:00")
        XCTAssertEqual(AlarmItem(dict: ["schedule_type": "timer"]).displayTime, "0:00")
        XCTAssertEqual(AlarmItem(dict: ["schedule_type": "timer"]).subtitle, "Timer")
        XCTAssertEqual(AlarmItem(dict: ["schedule_type": "other"]).displayTime, "--:--")
        XCTAssertEqual(AlarmItem(dict: ["schedule_type": "other"]).subtitle, "")

        func days(_ d: [String]) -> String? {
            AlarmItem(dict: ["schedule_type": "relative", "repeat_days": d]).weekdayLabel
        }
        XCTAssertEqual(days(["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]), "Everyday")
        XCTAssertEqual(days(["Mon", "Tue", "Wed", "Thu", "Fri"]), "Weekdays")
        XCTAssertEqual(days(["Fri", "Mon", "Tue", "Wed", "Thu"]), "Mon, Tue, Wed, Thu, Fri",
                       "only the exact Mon…Fri order reads as Weekdays")
        XCTAssertEqual(days(["Sat", "Sun"]), "Weekends")
        XCTAssertEqual(days(["Sun", "Sat"]), "Weekends")
        XCTAssertEqual(days(["Wed"]), "Wed")
        XCTAssertEqual(days(["Fri", "Mon", "Wed"]), "Mon, Wed, Fri")
        XCTAssertNil(days([]))
        XCTAssertNil(AlarmItem(dict: ["countdown_seconds": 5]).weekdayLabel)
        XCTAssertNil(AlarmItem(dict: ["schedule_type": "fixed"]).weekdayLabel)
    }

    func testFixedAlarmDateTextUsesTheDeviceFormatters() {
        let date = local(daysFromNow: 2, hour: 8, minute: 0)
        let item = AlarmItem(dict: ["schedule_type": "fixed", "fire_date": iso(date)])
        let medium = DateFormatter()
        medium.dateStyle = .medium
        medium.timeStyle = .none
        XCTAssertEqual(item.subtitle, medium.string(from: date))
        let weekday = DateFormatter()
        weekday.dateFormat = "EEE"
        XCTAssertEqual(item.weekdayLabel, weekday.string(from: date))
    }

    func testWeekSectionsPutUndatedFirstThenWeeksInOrder() {
        let cal = Calendar.current
        let thisWeekStart = cal.dateInterval(of: .weekOfYear, for: Date())!.start
        let thisWeek = cal.date(byAdding: .hour, value: 30, to: thisWeekStart)!
        let nextWeek = cal.date(byAdding: .day, value: 8, to: thisWeekStart)!
        let later = cal.date(byAdding: .day, value: 22, to: thisWeekStart)!
        let laterStart = cal.dateInterval(of: .weekOfYear, for: later)!.start
        let md = DateFormatter()
        md.dateFormat = "M/d"
        let laterTitle = "\(md.string(from: laterStart)) – \(md.string(from: cal.date(byAdding: .day, value: 6, to: laterStart)!))"

        let vm = AlarmListViewModel()
        vm.alarms = [
            AlarmItem(dict: ["id": "later", "schedule_type": "fixed", "fire_date": iso(later)]),
            AlarmItem(dict: ["id": "timer", "countdown_seconds": 60]),
            AlarmItem(dict: ["id": "next", "schedule_type": "fixed", "fire_date": iso(nextWeek)]),
            AlarmItem(dict: ["id": "this", "schedule_type": "fixed", "fire_date": iso(thisWeek)]),
            AlarmItem(dict: ["id": "daily", "schedule_type": "relative", "time": "07:00"]),
        ]
        let sections = vm.groupedByWeek
        XCTAssertEqual(sections.map(\.title), ["Repeating & Timers", "This Week", "Next Week", laterTitle])
        XCTAssertEqual(sections.map { $0.alarms.map(\.id) }, [["timer", "daily"], ["this"], ["next"], ["later"]])

        vm.delete(id: "next")
        XCTAssertEqual(vm.alarms.map(\.id), ["later", "timer", "this", "daily"])
        vm.clearAll()
        XCTAssertTrue(vm.alarms.isEmpty)
        XCTAssertTrue(vm.groupedByWeek.isEmpty)
    }
}
