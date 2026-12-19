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
        lastChat: SuggestionInputs.LastChat? = nil,
        lastUse: Date? = nil,
        tryThisCandidates: [String] = []
    ) -> SuggestionInputs {
        let base = now ?? self.now
        return SuggestionInputs(
            now: base, calendar: calendar ?? cal, enabled: enabled, eventCounts: eventCounts,
            taskUses: taskUses, routineCandidates: routineCandidates, lastChat: lastChat,
            lastUse: lastUse ?? base, tryThisCandidates: tryThisCandidates)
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

    func testP9PickUpTwentyFourHoursAfterLastMessage() {
        let last = at(day: 0, hour: 12)
        let chat = SuggestionInputs.LastChat(id: "c1", title: "Trip plan", lastMessageAt: last, endedOpen: true)
        let plan = SuggestionPlanner.plan(inputs(lastChat: chat), history: .init())
        XCTAssertEqual(plan.count, 1)
        XCTAssertEqual(plan[0].kind, .pickUp)
        XCTAssertEqual(plan[0].fireAt, at(day: 1, hour: 12))
        XCTAssertEqual(plan[0].sessionId, "c1")
        XCTAssertEqual(plan[0].sessionTitle, "Trip plan")
    }

    func testP10PickUpLateAtNightMovesToMorning() {
        let chat = SuggestionInputs.LastChat(id: "c1", title: "T", lastMessageAt: at(day: -1, hour: 23, minute: 30), endedOpen: true)
        let plan = SuggestionPlanner.plan(inputs(lastChat: chat), history: .init())
        XCTAssertEqual(kinds(plan, .pickUp).first?.fireAt, at(day: 1, hour: 9))
    }

    func testP11ChatNotEndedOpenGetsNoPickUp() {
        let chat = SuggestionInputs.LastChat(id: "c1", title: "T", lastMessageAt: at(day: 0, hour: 12), endedOpen: false)
        let plan = SuggestionPlanner.plan(inputs(lastChat: chat), history: .init())
        XCTAssertTrue(kinds(plan, .pickUp).isEmpty)
    }

    func testP12TryThisSchedulesNextDayFirstAndEveryFiveDaysAfter() {
        // First time after opting in: tomorrow at 11:00, then 5 days later.
        let initial = SuggestionPlanner.plan(inputs(tryThisCandidates: ["agenda", "weather", "web"]), history: .init())
        XCTAssertEqual(initial.count, 2)
        XCTAssertEqual(initial[0].kind, .tryThis)
        XCTAssertEqual(initial[0].fireAt, at(day: 1, hour: 11))
        XCTAssertEqual(initial[0].taskId, "agenda")
        XCTAssertEqual(initial[1].fireAt, at(day: 6, hour: 11))
        XCTAssertEqual(initial[1].taskId, "weather")

        // After one has fired, subsequent ideas pace at +5 and +12 days from the last try-this delivery.
        var history = SuggestionHistory()
        history.deliveries = [.init(kind: .tryThis, fireAt: at(day: -2, hour: 11), key: "agenda", tapped: true, settled: true)]
        let ongoing = SuggestionPlanner.plan(inputs(tryThisCandidates: ["weather", "web"]), history: history)
        XCTAssertEqual(ongoing.count, 2)
        XCTAssertEqual(ongoing[0].fireAt, at(day: 3, hour: 11))
        XCTAssertEqual(ongoing[0].taskId, "weather")
        XCTAssertEqual(ongoing[1].fireAt, at(day: 10, hour: 11))
        XCTAssertEqual(ongoing[1].taskId, "web")
    }

    func testTryThisOverdueAnchorClampsToNextElevenAm() {
        let morning = at(day: 0, hour: 9)
        let morningPlan = SuggestionPlanner.plan(
            inputs(now: morning, lastUse: at(day: -4, hour: 10), tryThisCandidates: ["web"]), history: .init())
        XCTAssertEqual(kinds(morningPlan, .tryThis).map(\.fireAt), [at(day: 0, hour: 11)])

        let afternoonPlan = SuggestionPlanner.plan(
            inputs(now: now, lastUse: at(day: -4, hour: 10), tryThisCandidates: ["web"]), history: .init())
        XCTAssertEqual(kinds(afternoonPlan, .tryThis).map(\.fireAt), [at(day: 1, hour: 11)])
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

    func testP14BriefAndTryThisBothPresent() {
        let plan = SuggestionPlanner.plan(
            inputs(eventCounts: [dayStart(1): 3], tryThisCandidates: ["agenda"]), history: .init())
        XCTAssertEqual(kinds(plan, .tomorrowBrief).first?.fireAt, at(day: 0, hour: 20))
        XCTAssertEqual(kinds(plan, .tryThis).first?.fireAt, at(day: 1, hour: 11))
    }

    func testP15DisabledKindIsSkippedOthersUnaffected() {
        let plan = SuggestionPlanner.plan(
            inputs(enabled: [.tryThis], eventCounts: [dayStart(1): 3], tryThisCandidates: ["agenda"]), history: .init())
        XCTAssertTrue(kinds(plan, .tomorrowBrief).isEmpty)
        XCTAssertEqual(kinds(plan, .tryThis).count, 1)
    }

    func testP16TwoMissesPauseKindForThirtyDays() {
        var history = SuggestionHistory()
        history.deliveries = [
            .init(kind: .tryThis, fireAt: at(day: -10, hour: 11), key: "agenda"),
            .init(kind: .tryThis, fireAt: at(day: -3, hour: 11), key: "weather"),
        ]
        let settled = SuggestionPlanner.settle(history, now: now)
        XCTAssertEqual(settled.pausedUntil["try-this"], cal.date(byAdding: .day, value: 30, to: now))
        XCTAssertEqual(settled.misses["try-this"] ?? 0, 0)
        XCTAssertTrue(settled.deliveries.allSatisfy(\.settled))
        let plan = SuggestionPlanner.plan(inputs(tryThisCandidates: ["agenda", "weather"]), history: settled)
        XCTAssertTrue(plan.isEmpty)
    }

    func testP17RecentUntappedDeliveryIsNotAMiss() {
        var history = SuggestionHistory()
        history.deliveries = [.init(kind: .pickUp, fireAt: now.addingTimeInterval(-3 * 3600), key: "c1")]
        let settled = SuggestionPlanner.settle(history, now: now)
        XCTAssertEqual(settled.misses["pick-up"] ?? 0, 0)
        XCTAssertNil(settled.pausedUntil["pick-up"])
    }

    func testP18PastEightPmSkipsTodaysBrief() {
        let late = at(day: 0, hour: 20, minute: 30)
        let plan = SuggestionPlanner.plan(inputs(now: late, eventCounts: [dayStart(1): 3]), history: .init())
        XCTAssertTrue(plan.filter { cal.isDate($0.fireAt, inSameDayAs: late) }.isEmpty)
    }

    func testP19OnePerDayAndInsideWindow() {
        var counts: [Date: Int] = [:]
        for d in 0...15 { counts[dayStart(d)] = 3 }
        let chat = SuggestionInputs.LastChat(id: "c1", title: "T", lastMessageAt: at(day: 0, hour: 12), endedOpen: true)
        let plan = SuggestionPlanner.plan(
            inputs(eventCounts: counts, taskUses: ["agenda": threeUses(at: 8), "weather": threeUses(at: 22)],
                   routineCandidates: ["agenda", "weather"], lastChat: chat,
                   tryThisCandidates: ["web", "research"]),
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

    func testP20OverduePickUpMovesIntoWindowAfterNow() {
        let chat = SuggestionInputs.LastChat(id: "c1", title: "T", lastMessageAt: now.addingTimeInterval(-30 * 3600), endedOpen: true)
        let plan = SuggestionPlanner.plan(inputs(lastChat: chat), history: .init())
        XCTAssertEqual(plan.count, 1)
        XCTAssertEqual(plan[0].kind, .pickUp)
        XCTAssertEqual(plan[0].fireAt, now.addingTimeInterval(3600))
        XCTAssertTrue(plan[0].fireAt > now)
        XCTAssertTrue(plan[0].fireAt <= chat.lastMessageAt.addingTimeInterval(3 * 86_400))
    }

    func testP21OverduePickUpLateEveningWaitsForTomorrowMorning() {
        let late = at(day: 0, hour: 21, minute: 30)
        let chat = SuggestionInputs.LastChat(id: "c1", title: "T", lastMessageAt: late.addingTimeInterval(-30 * 3600), endedOpen: true)
        let plan = SuggestionPlanner.plan(inputs(now: late, lastChat: chat), history: .init())
        XCTAssertEqual(plan.first?.fireAt, at(day: 1, hour: 9))
    }

    // B1: one per day holds across replans.
    func testDeliveryEarlierTodayLeavesTodayEmpty() {
        var history = SuggestionHistory()
        history.deliveries = [.init(kind: .tryThis, fireAt: at(day: 0, hour: 11), key: "web")]
        let chat = SuggestionInputs.LastChat(id: "c1", title: "T", lastMessageAt: now.addingTimeInterval(-30 * 3600), endedOpen: true)
        let plan = SuggestionPlanner.plan(inputs(eventCounts: [dayStart(1): 3], lastChat: chat), history: history)
        XCTAssertTrue(plan.filter { cal.isDate($0.fireAt, inSameDayAs: now) }.isEmpty)
        XCTAssertTrue(kinds(plan, .tomorrowBrief).isEmpty, "today's brief is dropped, not moved")
        XCTAssertEqual(kinds(plan, .pickUp).first?.fireAt, at(day: 1, hour: 15), "the pick-up moves to tomorrow")
    }

    // B3: settle boundaries.
    func testTappedDeliveryOlderThanADayIsAHitAndResetsTheCount() {
        var history = SuggestionHistory()
        history.misses["try-this"] = 1
        history.deliveries = [.init(kind: .tryThis, fireAt: now.addingTimeInterval(-30 * 3600), key: "web", tapped: true)]
        let settled = SuggestionPlanner.settle(history, now: now)
        XCTAssertEqual(settled.misses["try-this"], 0)
        XCTAssertNil(settled.pausedUntil["try-this"])
    }

    func testHitBetweenTwoMissesBreaksTheRun() {
        var history = SuggestionHistory()
        history.deliveries = [
            .init(kind: .pickUp, fireAt: at(day: -5, hour: 12), key: "a"),
            .init(kind: .pickUp, fireAt: at(day: -4, hour: 12), key: "b", tapped: true),
            .init(kind: .pickUp, fireAt: at(day: -3, hour: 12), key: "c"),
        ]
        let settled = SuggestionPlanner.settle(history, now: now)
        XCTAssertEqual(settled.misses["pick-up"], 1)
        XCTAssertNil(settled.pausedUntil["pick-up"])
    }

    func testUntappedDeliveryExactlyADayOldIsAHit() {
        var history = SuggestionHistory()
        history.misses["make-routine"] = 1
        history.deliveries = [.init(kind: .makeRoutine, fireAt: now.addingTimeInterval(-24 * 3600), key: "agenda")]
        let settled = SuggestionPlanner.settle(history, now: now)
        XCTAssertEqual(settled.misses["make-routine"], 0)
        XCTAssertNil(settled.pausedUntil["make-routine"])
    }

    // B4: displacement.
    func testDisplacedTryThisSlidesToNextFreeDay() {
        // Day 1 holds both a brief (day 2 is busy) and the first try-this; the try-this slides to day 2.
        let plan = SuggestionPlanner.plan(
            inputs(eventCounts: [dayStart(2): 3], tryThisCandidates: ["web", "research"]), history: .init())
        XCTAssertEqual(kinds(plan, .tomorrowBrief).map(\.fireAt), [at(day: 1, hour: 20)])
        XCTAssertEqual(kinds(plan, .tryThis).map(\.fireAt), [at(day: 2, hour: 11), at(day: 6, hour: 11)])
        XCTAssertEqual(kinds(plan, .tryThis).map(\.taskId), ["web", "research"])
    }

    func testDisplacedPickUpMovesToTheNextFreeDay() {
        let chat = SuggestionInputs.LastChat(id: "c1", title: "T", lastMessageAt: at(day: 0, hour: 12), endedOpen: true)
        let plan = SuggestionPlanner.plan(inputs(eventCounts: [dayStart(2): 3], lastChat: chat), history: .init())
        XCTAssertEqual(kinds(plan, .tomorrowBrief).map(\.fireAt), [at(day: 1, hour: 20)])
        XCTAssertEqual(kinds(plan, .pickUp).map(\.fireAt), [at(day: 2, hour: 12)])
    }

    func testPickUpDisplacedPastItsThreeDaysIsDropped() {
        // Briefs hold days 1 and 2; the routine they push moves to day 3 and outranks the pick-up there.
        // The pick-up (valid until day 3 12:00) would need day 4.
        let chat = SuggestionInputs.LastChat(id: "c1", title: "T", lastMessageAt: at(day: 0, hour: 12), endedOpen: true)
        let plan = SuggestionPlanner.plan(
            inputs(eventCounts: [dayStart(2): 3, dayStart(3): 3], taskUses: ["agenda": threeUses(at: 8)],
                   routineCandidates: ["agenda"], lastChat: chat),
            history: .init())
        XCTAssertEqual(kinds(plan, .tomorrowBrief).map(\.fireAt), [at(day: 1, hour: 20), at(day: 2, hour: 20)])
        XCTAssertEqual(kinds(plan, .makeRoutine).map(\.fireAt), [at(day: 3, hour: 9)])
        XCTAssertTrue(kinds(plan, .pickUp).isEmpty)
    }

    func testOverduePickUpFiresOnAWholeSecond() {
        let ragged = now.addingTimeInterval(0.4938267)
        let chat = SuggestionInputs.LastChat(id: "c1", title: "T", lastMessageAt: now.addingTimeInterval(-30 * 3600), endedOpen: true)
        let plan = SuggestionPlanner.plan(inputs(now: ragged, lastChat: chat), history: .init())
        XCTAssertEqual(plan.first?.fireAt, now.addingTimeInterval(3600))
        let seconds = plan.first?.fireAt.timeIntervalSince1970 ?? 0.5
        XCTAssertEqual(seconds, seconds.rounded(.down))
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

        // try-this lands on the transition day at 11:00 (both initial opt-in and post-delivery cadence).
        plan = SuggestionPlanner.plan(
            inputs(now: start, calendar: ny, lastUse: start, tryThisCandidates: ["agenda", "weather"]),
            history: .init())
        let tries = kinds(plan, .tryThis)
        XCTAssertEqual(tries.count, 2)
        XCTAssertTrue(ny.isDate(tries[0].fireAt, inSameDayAs: local(0, 12)))
        for t in tries { assertWallClock(t, ny, hour: 11) }

        var priorTry = SuggestionHistory()
        priorTry.deliveries = [.init(kind: .tryThis, fireAt: local(-5, 11), key: "web", tapped: true, settled: true)]
        plan = SuggestionPlanner.plan(
            inputs(now: start, calendar: ny, lastUse: start, tryThisCandidates: ["agenda", "weather"]),
            history: priorTry)
        let recurringTries = kinds(plan, .tryThis)
        XCTAssertEqual(recurringTries.count, 2)
        XCTAssertTrue(ny.isDate(recurringTries[0].fireAt, inSameDayAs: local(0, 12)))
        for t in recurringTries { assertWallClock(t, ny, hour: 11) }

        // Briefs at 20:00; pick-up moved to 09:00 on the transition day (24 h is elapsed time).
        let chat = SuggestionInputs.LastChat(id: "c1", title: "T", lastMessageAt: local(-1, 8), endedOpen: true)
        plan = SuggestionPlanner.plan(
            inputs(now: start, calendar: ny, eventCounts: [ny.startOfDay(for: local(0, 12)): 3], lastChat: chat),
            history: .init())
        assertWallClock(kinds(plan, .tomorrowBrief).first, ny, hour: 20)
        assertWallClock(kinds(plan, .pickUp).first, ny, hour: 9)
        XCTAssertTrue(ny.isDate(kinds(plan, .pickUp)[0].fireAt, inSameDayAs: local(0, 12)))

        // Everything together stays one per day, inside the window, on exact times.
        var counts: [Date: Int] = [:]
        for d in -1...16 { counts[ny.startOfDay(for: local(d, 12))] = 3 }
        plan = SuggestionPlanner.plan(
            inputs(now: start, calendar: ny, eventCounts: counts, taskUses: ["agenda": uses(22)],
                   routineCandidates: ["agenda"], lastChat: chat, lastUse: start,
                   tryThisCandidates: ["web", "research"]),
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
