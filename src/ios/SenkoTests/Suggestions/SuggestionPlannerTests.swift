import XCTest
@testable import Senko

final class SuggestionPlannerTests: XCTestCase {
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Mexico_City")!
        return c
    }()

    /// A fixed Wednesday, 14:00 local.
    private var now: Date { at(day: 0, hour: 14) }
    private var today: Date { cal.startOfDay(for: now) }

    private func at(day: Int, hour: Int, minute: Int = 0) -> Date {
        var parts = DateComponents(year: 2026, month: 11, day: 18 + day, hour: hour, minute: minute)
        parts.timeZone = cal.timeZone
        return cal.date(from: parts)!
    }

    private func dayStart(_ offset: Int) -> Date {
        cal.date(byAdding: .day, value: offset, to: today)!
    }

    private func inputs(
        now: Date? = nil,
        calendar: Calendar? = nil,
        enabled: Set<SuggestionKind> = Set(SuggestionKind.allCases),
        eventCounts: [Date: Int]? = nil,
        taskUses: [String: [Date]] = [:],
        routineCandidates: Set<String> = [],
        followUps: [SuggestionFollowUp] = []
    ) -> SuggestionInputs {
        let base = now ?? self.now
        return SuggestionInputs(
            now: base, calendar: calendar ?? cal, enabled: enabled, eventCounts: eventCounts,
            taskUses: taskUses, routineCandidates: routineCandidates, followUps: followUps)
    }

    private func threeUses(at hour: Int) -> [Date] {
        [at(day: -1, hour: hour), at(day: -3, hour: hour), at(day: -5, hour: hour)]
    }

    private func kinds(_ plan: [PlannedSuggestion], _ kind: SuggestionKind) -> [PlannedSuggestion] {
        plan.filter { $0.kind == kind }
    }

    func testP1ThreeEventsTomorrowPlansBrief() {
        let plan = SuggestionPlanner.plan(inputs(eventCounts: [dayStart(1): 3]), history: .init())
        XCTAssertEqual(plan.count, 1)
        XCTAssertEqual(plan[0].kind, .tomorrowBrief)
        XCTAssertEqual(plan[0].fireAt, at(day: 0, hour: 20))
        XCTAssertEqual(plan[0].eventCount, 3)
    }

    func testP2OneEventTomorrowPlansNothing() {
        let plan = SuggestionPlanner.plan(inputs(eventCounts: [dayStart(1): 1]), history: .init())
        XCTAssertTrue(kinds(plan, .tomorrowBrief).isEmpty)
    }

    func testP3NoCalendarAccessPlansNoBrief() {
        let plan = SuggestionPlanner.plan(inputs(eventCounts: nil), history: .init())
        XCTAssertTrue(kinds(plan, .tomorrowBrief).isEmpty)
    }

    func testP4BriefCappedAtTwoInAnySevenDays() {
        var counts: [Date: Int] = [:]
        for d in 0...15 { counts[dayStart(d)] = 2 }
        let plan = SuggestionPlanner.plan(inputs(eventCounts: counts), history: .init())
        let days = kinds(plan, .tomorrowBrief).map { cal.dateComponents([.day], from: today, to: cal.startOfDay(for: $0.fireAt)).day! }
        XCTAssertFalse(days.isEmpty)
        for start in -6...14 {
            let inWindow = days.filter { $0 >= start && $0 < start + 7 }
            XCTAssertLessThanOrEqual(inWindow.count, 2, "window starting day \(start)")
        }
    }

    func testP5RoutineAfterThreeUses() {
        let plan = SuggestionPlanner.plan(
            inputs(taskUses: ["agenda": threeUses(at: 8)], routineCandidates: ["agenda"]), history: .init())
        XCTAssertEqual(plan.count, 1)
        XCTAssertEqual(plan[0].kind, .makeRoutine)
        XCTAssertEqual(plan[0].taskId, "agenda")
        XCTAssertEqual(plan[0].fireAt, at(day: 1, hour: 9))
        XCTAssertEqual(plan[0].usualHour, 8)
        XCTAssertEqual(plan[0].usualMinute, 0)
    }

    func testP6AttendedTaskGetsNoRoutine() {
        // "rewrite" is not unattended, so callers never put it in routineCandidates.
        let plan = SuggestionPlanner.plan(
            inputs(taskUses: ["rewrite": threeUses(at: 8)], routineCandidates: []), history: .init())
        XCTAssertTrue(kinds(plan, .makeRoutine).isEmpty)
    }

    func testP7ExistingRoutineGetsNoSuggestion() {
        // A task whose prompt already has a routine is filtered out of routineCandidates.
        let plan = SuggestionPlanner.plan(
            inputs(taskUses: ["agenda": threeUses(at: 8)], routineCandidates: []), history: .init())
        XCTAssertTrue(kinds(plan, .makeRoutine).isEmpty)
    }

    func testP8AlreadyOfferedRoutineIsNotRepeated() {
        var history = SuggestionHistory()
        history.deliveries = [.init(kind: .makeRoutine, fireAt: at(day: -4, hour: 9), key: "agenda", tapped: false, settled: true)]
        let plan = SuggestionPlanner.plan(
            inputs(taskUses: ["agenda": threeUses(at: 8)], routineCandidates: ["agenda"]), history: history)
        XCTAssertTrue(kinds(plan, .makeRoutine).isEmpty)
    }

    func testP13BriefWinsDayAndRoutineMovesOn() {
        let plan = SuggestionPlanner.plan(
            inputs(eventCounts: [dayStart(2): 3], taskUses: ["agenda": threeUses(at: 8)], routineCandidates: ["agenda"]),
            history: .init())
        let tomorrow = plan.filter { cal.isDate($0.fireAt, inSameDayAs: dayStart(1)) }
        XCTAssertEqual(tomorrow.map(\.kind), [.tomorrowBrief])
        let routine = kinds(plan, .makeRoutine)
        XCTAssertEqual(routine.count, 1)
        XCTAssertEqual(routine[0].fireAt, at(day: 2, hour: 9))
    }

    func testP18PastEightPmSkipsTodaysBrief() {
        let late = at(day: 0, hour: 20, minute: 30)
        let plan = SuggestionPlanner.plan(inputs(now: late, eventCounts: [dayStart(1): 3]), history: .init())
        XCTAssertTrue(plan.filter { cal.isDate($0.fireAt, inSameDayAs: late) }.isEmpty)
    }

    func testP19OnePerDayAndInsideWindow() {
        var counts: [Date: Int] = [:]
        for d in 0...15 { counts[dayStart(d)] = 3 }
        let plan = SuggestionPlanner.plan(
            inputs(eventCounts: counts, taskUses: ["agenda": threeUses(at: 8), "weather": threeUses(at: 22)],
                   routineCandidates: ["agenda", "weather"],
                   followUps: [followUp("trip", at: at(day: 3, hour: 23)), followUp("exam", at: at(day: 6, hour: 7))]),
            history: .init())
        XCTAssertGreaterThan(plan.count, 3)
        let days = plan.map { cal.startOfDay(for: $0.fireAt) }
        XCTAssertEqual(Set(days).count, days.count)
        for item in plan {
            let c = cal.dateComponents([.hour, .minute], from: item.fireAt)
            let minutes = c.hour! * 60 + c.minute!
            XCTAssertTrue(minutes >= 9 * 60 && minutes <= 21 * 60, "\(item.kind) at \(minutes)")
        }
        XCTAssertEqual(plan.map(\.fireAt), plan.map(\.fireAt).sorted())
    }

    // B3: settle boundaries.
    func testTappedDeliveryOlderThanADayIsAHitAndResetsTheCount() {
        var history = SuggestionHistory()
        history.misses["follow-up"] = 1
        history.deliveries = [.init(kind: .followUp, fireAt: now.addingTimeInterval(-30 * 3600), key: "web", tapped: true)]
        let settled = SuggestionPlanner.settle(history, now: now)
        XCTAssertEqual(settled.misses["follow-up"], 0)
        XCTAssertNil(settled.pausedUntil["follow-up"])
    }

    func testHitBetweenTwoMissesBreaksTheRun() {
        var history = SuggestionHistory()
        history.deliveries = [
            .init(kind: .followUp, fireAt: at(day: -5, hour: 12), key: "a"),
            .init(kind: .followUp, fireAt: at(day: -4, hour: 12), key: "b", tapped: true),
            .init(kind: .followUp, fireAt: at(day: -3, hour: 12), key: "c"),
        ]
        let settled = SuggestionPlanner.settle(history, now: now)
        XCTAssertEqual(settled.misses["follow-up"], 1)
        XCTAssertNil(settled.pausedUntil["follow-up"])
    }

    // MARK: Follow-ups

    private func followUp(_ topic: String, at date: Date) -> SuggestionFollowUp {
        .init(topic: topic, fireAt: date, text: "Text \(topic)", prompt: "Prompt \(topic)", note: "note",
              noteFile: "2026-11-18.md", sessionId: "c1")
    }

    func testNothingKnownPlansNothing() {
        XCTAssertTrue(SuggestionPlanner.plan(inputs(), history: .init()).isEmpty)
    }

    func testFollowUpFiresAtItsTimeInsideTheWindow() {
        let plan = SuggestionPlanner.plan(inputs(followUps: [
            followUp("a", at: at(day: 2, hour: 10)), followUp("b", at: at(day: 12, hour: 23)),
        ]), history: .init())
        XCTAssertEqual(plan.map(\.fireAt), [at(day: 2, hour: 10), at(day: 12, hour: 21)])
        XCTAssertEqual(plan.map(\.followUp?.topic), ["a", "b"])
    }

    func testFollowUpTakesTheDayAndTheBriefIsDropped() {
        let plan = SuggestionPlanner.plan(
            inputs(eventCounts: [dayStart(3): 4], followUps: [followUp("a", at: at(day: 2, hour: 10))]), history: .init())
        XCTAssertEqual(plan.map(\.kind), [.followUp])
    }

    func testAtMostTwoFollowUpsInSevenDays() {
        let all = (1...10).map { followUp("t\($0)", at: at(day: $0, hour: 10)) }
        let plan = SuggestionPlanner.plan(inputs(followUps: all), history: .init())
        XCTAssertEqual(plan.map(\.fireAt), [1, 2, 8, 9].map { at(day: $0, hour: 10) })
    }

    func testDeliveredFollowUpsCountTowardTheWeek() {
        var history = SuggestionHistory()
        history.deliveries = [-1, -2].map { .init(kind: .followUp, fireAt: at(day: $0, hour: 10), key: "x", tapped: true, settled: true) }
        let plan = SuggestionPlanner.plan(inputs(followUps: [followUp("a", at: at(day: 2, hour: 10))]), history: history)
        XCTAssertTrue(plan.isEmpty)
    }

    func testFollowUpIsDroppedNotMovedWhenTodayIsTaken() {
        var history = SuggestionHistory()
        history.deliveries = [.init(kind: .makeRoutine, fireAt: at(day: 0, hour: 11), key: "agenda")]
        let plan = SuggestionPlanner.plan(inputs(followUps: [followUp("a", at: at(day: 0, hour: 18))]), history: history)
        XCTAssertTrue(plan.isEmpty)
    }

    func testDeclinedTurnedOffAndPastFollowUpsAreNotPlanned() {
        var history = SuggestionHistory()
        history.declinedTopics = ["a"]
        let a = followUp("a", at: at(day: 2, hour: 10))
        XCTAssertTrue(SuggestionPlanner.plan(inputs(followUps: [a]), history: history).isEmpty)
        XCTAssertTrue(SuggestionPlanner.plan(inputs(enabled: [.tomorrowBrief], followUps: [a]), history: .init()).isEmpty)
        XCTAssertTrue(SuggestionPlanner.plan(inputs(followUps: [followUp("b", at: at(day: 0, hour: 10))]), history: .init()).isEmpty)
    }

    func testTwoIgnoredFollowUpsPauseThemForThirtyDays() {
        var history = SuggestionHistory()
        history.deliveries = [
            .init(kind: .followUp, fireAt: at(day: -10, hour: 11), key: "a"),
            .init(kind: .followUp, fireAt: at(day: -3, hour: 11), key: "b"),
        ]
        let settled = SuggestionPlanner.settle(history, now: now)
        XCTAssertEqual(settled.pausedUntil["follow-up"], now.addingTimeInterval(30 * 86_400))
        XCTAssertTrue(SuggestionPlanner.plan(inputs(followUps: [followUp("c", at: at(day: 5, hour: 10))]), history: settled).isEmpty)
    }

    /// Opening the app is not a sign that a suggestion was useful, so an untapped one waits its day and then counts as a miss.
    func testOpeningTheAppIsNotAHit() {
        var history = SuggestionHistory()
        history.deliveries = [.init(kind: .followUp, fireAt: now.addingTimeInterval(-3 * 3600), key: "a")]
        let early = SuggestionPlanner.settle(history, now: now)
        XCTAssertFalse(early.deliveries[0].settled)
        XCTAssertNil(early.misses["follow-up"])
        let late = SuggestionPlanner.settle(early, now: now.addingTimeInterval(22 * 3600))
        XCTAssertTrue(late.deliveries[0].settled)
        XCTAssertEqual(late.misses["follow-up"], 1)
    }

    private func assertWallClock(_ item: PlannedSuggestion?, _ calendar: Calendar, hour: Int, minute: Int = 0, line: Int = #line) {
        guard let item else { return XCTAssertTrue(false, "missing suggestion at line \(line)") }
        let c = calendar.dateComponents([.hour, .minute], from: item.fireAt)
        XCTAssertEqual(c.hour, hour, "\(item.kind) hour")
        XCTAssertEqual(c.minute, minute, "\(item.kind) minute")
    }

    /// DST transition days keep the intended local wall-clock time (America/New_York).
    private func runDSTScenario(transition: DateComponents, calendar ny: Calendar) {
        func local(_ dayOffset: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            var parts = transition
            parts.day = transition.day! + dayOffset
            parts.hour = hour
            parts.minute = minute
            parts.timeZone = ny.timeZone
            return ny.date(from: parts)!
        }
        let start = local(-1, 14)
        func uses(_ hour: Int) -> [Date] { [local(-2, hour), local(-4, hour), local(-6, hour)] }

        // Evening routines clamp to 21:00 on the transition day; the displaced one keeps 21:00 a day later.
        var plan = SuggestionPlanner.plan(
            inputs(now: start, calendar: ny, taskUses: ["agenda": uses(22), "weather": uses(22)],
                   routineCandidates: ["agenda", "weather"]),
            history: .init())
        let routines = kinds(plan, .makeRoutine)
        XCTAssertEqual(routines.count, 2)
        XCTAssertTrue(ny.isDate(routines[0].fireAt, inSameDayAs: local(0, 12)))
        for r in routines { assertWallClock(r, ny, hour: 21) }

        // Early-morning routine clamps to 09:00.
        plan = SuggestionPlanner.plan(
            inputs(now: start, calendar: ny, taskUses: ["agenda": uses(6)], routineCandidates: ["agenda"]),
            history: .init())
        assertWallClock(kinds(plan, .makeRoutine).first, ny, hour: 9)
        XCTAssertTrue(ny.isDate(kinds(plan, .makeRoutine)[0].fireAt, inSameDayAs: local(0, 12)))

        // Briefs at 20:00; an early follow-up moves to 09:00 on the transition day.
        let early = followUp("early", at: local(0, 8))
        plan = SuggestionPlanner.plan(
            inputs(now: start, calendar: ny, eventCounts: [ny.startOfDay(for: local(0, 12)): 3], followUps: [early]),
            history: .init())
        assertWallClock(kinds(plan, .tomorrowBrief).first, ny, hour: 20)
        assertWallClock(kinds(plan, .followUp).first, ny, hour: 9)
        XCTAssertTrue(ny.isDate(kinds(plan, .followUp)[0].fireAt, inSameDayAs: local(0, 12)))

        // Everything together stays one per day, inside the window, on exact times.
        var counts: [Date: Int] = [:]
        for d in -1...16 { counts[ny.startOfDay(for: local(d, 12))] = 3 }
        plan = SuggestionPlanner.plan(
            inputs(now: start, calendar: ny, eventCounts: counts, taskUses: ["agenda": uses(22)],
                   routineCandidates: ["agenda"], followUps: [early]),
            history: .init())
        XCTAssertGreaterThan(plan.count, 3)
        XCTAssertEqual(Set(plan.map { ny.startOfDay(for: $0.fireAt) }).count, plan.count)
        for item in plan {
            let c = ny.dateComponents([.hour, .minute], from: item.fireAt)
            let m = c.hour! * 60 + c.minute!
            XCTAssertTrue(m >= 9 * 60 && m <= 21 * 60, "\(item.kind) at \(m)")
        }
    }

    func testP22DSTFallBackKeepsWallClockTimes() {
        var ny = Calendar(identifier: .gregorian)
        ny.timeZone = TimeZone(identifier: "America/New_York")!
        runDSTScenario(transition: DateComponents(year: 2026, month: 11, day: 1), calendar: ny)
    }

    func testP23DSTSpringForwardKeepsWallClockTimes() {
        var ny = Calendar(identifier: .gregorian)
        ny.timeZone = TimeZone(identifier: "America/New_York")!
        runDSTScenario(transition: DateComponents(year: 2027, month: 3, day: 14), calendar: ny)
    }
}
