package com.usesenko.app.suggestions

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

class SuggestionPlannerTest {
    private val zone = ZoneId.of("America/Mexico_City")
    private val hourMs = 3_600_000L
    private val dayMs = 86_400_000L

    /** A fixed Wednesday, 14:00 local. */
    private val now = at(0, 14)
    private val today = LocalDate.of(2026, 11, 18)

    private fun at(day: Int, hour: Int, minute: Int = 0, z: ZoneId = zone, base: LocalDate = LocalDate.of(2026, 11, 18)): Long =
        base.plusDays(day.toLong()).atTime(hour, minute).atZone(z).toInstant().toEpochMilli()

    private fun dayStart(offset: Int): LocalDate = today.plusDays(offset.toLong())

    private fun inputs(
        now: Long = this.now,
        zone: ZoneId = this.zone,
        enabled: Set<SuggestionKind> = SuggestionKind.entries.toSet(),
        eventCounts: Map<LocalDate, Int>? = null,
        taskUses: Map<String, List<Long>> = emptyMap(),
        routineCandidates: Set<String> = emptySet(),
        followUps: List<SuggestionFollowUp> = emptyList(),
    ) = SuggestionInputs(now, zone, enabled, eventCounts, taskUses, routineCandidates, followUps)

    private fun followUp(topic: String, at: Long) =
        SuggestionFollowUp(topic, at, "Text $topic", "Prompt $topic", "note", "2026-11-18.md", "c1")

    private fun threeUses(hour: Int) = listOf(at(-1, hour), at(-3, hour), at(-5, hour))

    private fun kinds(plan: List<PlannedSuggestion>, kind: SuggestionKind) = plan.filter { it.kind == kind }

    private fun localDate(ms: Long, z: ZoneId = zone) = Instant.ofEpochMilli(ms).atZone(z).toLocalDate()

    private fun minutesOf(ms: Long, z: ZoneId = zone): Int = Instant.ofEpochMilli(ms).atZone(z).let { it.hour * 60 + it.minute }

    @Test fun p1ThreeEventsTomorrowPlansBrief() {
        val plan = SuggestionPlanner.plan(inputs(eventCounts = mapOf(dayStart(1) to 3)), SuggestionHistory())
        assertEquals(1, plan.size)
        assertEquals(SuggestionKind.TOMORROW_BRIEF, plan[0].kind)
        assertEquals(at(0, 20), plan[0].fireAt)
        assertEquals(3, plan[0].eventCount)
    }

    @Test fun p2OneEventTomorrowPlansNothing() {
        val plan = SuggestionPlanner.plan(inputs(eventCounts = mapOf(dayStart(1) to 1)), SuggestionHistory())
        assertTrue(kinds(plan, SuggestionKind.TOMORROW_BRIEF).isEmpty())
    }

    @Test fun p3NoCalendarAccessPlansNoBrief() {
        val plan = SuggestionPlanner.plan(inputs(eventCounts = null), SuggestionHistory())
        assertTrue(kinds(plan, SuggestionKind.TOMORROW_BRIEF).isEmpty())
    }

    @Test fun p4BriefCappedAtTwoInAnySevenDays() {
        val counts = (0..15).associate { dayStart(it) to 2 }
        val plan = SuggestionPlanner.plan(inputs(eventCounts = counts), SuggestionHistory())
        val days = kinds(plan, SuggestionKind.TOMORROW_BRIEF).map { java.time.temporal.ChronoUnit.DAYS.between(today, localDate(it.fireAt)).toInt() }
        assertFalse(days.isEmpty())
        for (start in -6..14) {
            val inWindow = days.filter { it >= start && it < start + 7 }
            assertTrue("window starting day $start", inWindow.size <= 2)
        }
    }

    @Test fun p5RoutineAfterThreeUses() {
        val plan = SuggestionPlanner.plan(
            inputs(taskUses = mapOf("agenda" to threeUses(8)), routineCandidates = setOf("agenda")), SuggestionHistory())
        assertEquals(1, plan.size)
        assertEquals(SuggestionKind.MAKE_ROUTINE, plan[0].kind)
        assertEquals("agenda", plan[0].taskId)
        assertEquals(at(1, 9), plan[0].fireAt)
        assertEquals(8, plan[0].usualHour)
        assertEquals(0, plan[0].usualMinute)
    }

    @Test fun p6AttendedTaskGetsNoRoutine() {
        // "rewrite" is not unattended, so callers never put it in routineCandidates.
        assertFalse(SuggestionTaskFacts.unattended("rewrite"))
        val plan = SuggestionPlanner.plan(
            inputs(taskUses = mapOf("rewrite" to threeUses(8)), routineCandidates = emptySet()), SuggestionHistory())
        assertTrue(kinds(plan, SuggestionKind.MAKE_ROUTINE).isEmpty())
    }

    @Test fun p7ExistingRoutineGetsNoSuggestion() {
        // A task whose prompt already has a routine is filtered out of routineCandidates.
        val plan = SuggestionPlanner.plan(
            inputs(taskUses = mapOf("agenda" to threeUses(8)), routineCandidates = emptySet()), SuggestionHistory())
        assertTrue(kinds(plan, SuggestionKind.MAKE_ROUTINE).isEmpty())
    }

    @Test fun p8AlreadyOfferedRoutineIsNotRepeated() {
        val history = SuggestionHistory(deliveries = listOf(
            SuggestionHistory.Delivery(SuggestionKind.MAKE_ROUTINE, at(-4, 9), "agenda", tapped = false, settled = true)))
        val plan = SuggestionPlanner.plan(
            inputs(taskUses = mapOf("agenda" to threeUses(8)), routineCandidates = setOf("agenda")), history)
        assertTrue(kinds(plan, SuggestionKind.MAKE_ROUTINE).isEmpty())
    }

    @Test fun p13BriefWinsDayAndRoutineMovesOn() {
        val plan = SuggestionPlanner.plan(
            inputs(eventCounts = mapOf(dayStart(2) to 3), taskUses = mapOf("agenda" to threeUses(8)), routineCandidates = setOf("agenda")),
            SuggestionHistory())
        val tomorrow = plan.filter { localDate(it.fireAt) == dayStart(1) }
        assertEquals(listOf(SuggestionKind.TOMORROW_BRIEF), tomorrow.map { it.kind })
        val routine = kinds(plan, SuggestionKind.MAKE_ROUTINE)
        assertEquals(1, routine.size)
        assertEquals(at(2, 9), routine[0].fireAt)
    }

    @Test fun p18PastEightPmSkipsTodaysBrief() {
        val late = at(0, 20, 30)
        val plan = SuggestionPlanner.plan(inputs(now = late, eventCounts = mapOf(dayStart(1) to 3)), SuggestionHistory())
        assertTrue(plan.none { localDate(it.fireAt) == localDate(late) })
    }

    @Test fun p19OnePerDayAndInsideWindow() {
        val counts = (0..15).associate { dayStart(it) to 3 }
        val plan = SuggestionPlanner.plan(
            inputs(eventCounts = counts, taskUses = mapOf("agenda" to threeUses(8), "weather" to threeUses(22)),
                routineCandidates = setOf("agenda", "weather"), followUps = listOf(followUp("trip", at(3, 23)), followUp("exam", at(6, 7)))),
            SuggestionHistory())
        assertTrue(plan.size > 3)
        val days = plan.map { localDate(it.fireAt) }
        assertEquals(days.size, days.toSet().size)
        for (item in plan) {
            val m = minutesOf(item.fireAt)
            assertTrue("${item.kind} at $m", m >= 9 * 60 && m <= 21 * 60)
        }
        assertEquals(plan.map { it.fireAt }, plan.map { it.fireAt }.sorted())
    }

    @Test fun nothingKnownPlansNothing() {
        assertTrue(SuggestionPlanner.plan(inputs(), SuggestionHistory()).isEmpty())
    }

    @Test fun followUpFiresAtItsTimeInsideTheWindowAndKeepsItsWords() {
        val plan = SuggestionPlanner.plan(inputs(followUps = listOf(followUp("a", at(2, 10)), followUp("b", at(12, 23)))), SuggestionHistory())
        assertEquals(listOf(at(2, 10), at(12, 21)), plan.map { it.fireAt })
        assertEquals(listOf("a", "b"), plan.map { it.taskId })
        assertEquals("Text a", plan[0].text)
        assertEquals(plan[0], PlannedSuggestion.fromJson(JSONObject(plan[0].toJson().toString())))
    }

    @Test fun followUpTakesTheDayAndTheBriefIsDropped() {
        val plan = SuggestionPlanner.plan(
            inputs(eventCounts = mapOf(dayStart(3) to 4), followUps = listOf(followUp("a", at(2, 10)))), SuggestionHistory())
        assertEquals(listOf(SuggestionKind.FOLLOW_UP), plan.map { it.kind })
    }

    @Test fun atMostTwoFollowUpsInSevenDaysCountingDelivered() {
        val all = (1..10).map { followUp("t$it", at(it, 10)) }
        assertEquals(listOf(1, 2, 8, 9).map { at(it, 10) }, SuggestionPlanner.plan(inputs(followUps = all), SuggestionHistory()).map { it.fireAt })
        val history = SuggestionHistory(deliveries = listOf(-1, -2).map {
            SuggestionHistory.Delivery(SuggestionKind.FOLLOW_UP, at(it, 10), "x", tapped = true, settled = true) })
        assertTrue(SuggestionPlanner.plan(inputs(followUps = listOf(followUp("a", at(2, 10)))), history).isEmpty())
    }

    @Test fun followUpIsDroppedNotMovedWhenTodayIsTaken() {
        val history = SuggestionHistory(deliveries = listOf(SuggestionHistory.Delivery(SuggestionKind.MAKE_ROUTINE, at(0, 11), "agenda")))
        assertTrue(SuggestionPlanner.plan(inputs(followUps = listOf(followUp("a", at(0, 18)))), history).isEmpty())
    }

    @Test fun declinedTurnedOffAndPastFollowUpsAreNotPlanned() {
        val a = listOf(followUp("a", at(2, 10)))
        val declined = SuggestionHistory(declinedTopics = setOf("a"))
        assertTrue(SuggestionPlanner.plan(inputs(followUps = a), declined).isEmpty())
        assertEquals(declined, SuggestionHistory.fromJson(JSONObject(declined.toJson().toString())))
        assertTrue(SuggestionPlanner.plan(inputs(enabled = setOf(SuggestionKind.TOMORROW_BRIEF), followUps = a), SuggestionHistory()).isEmpty())
        assertTrue(SuggestionPlanner.plan(inputs(followUps = listOf(followUp("b", at(0, 10)))), SuggestionHistory()).isEmpty())
    }

    @Test fun twoIgnoredFollowUpsPauseThemForThirtyDays() {
        val settled = SuggestionPlanner.settle(SuggestionHistory(deliveries = listOf(
            SuggestionHistory.Delivery(SuggestionKind.FOLLOW_UP, at(-10, 11), "a"),
            SuggestionHistory.Delivery(SuggestionKind.FOLLOW_UP, at(-3, 11), "b")), declinedTopics = setOf("z")), now)
        assertEquals(now + 30 * dayMs, settled.pausedUntil["follow-up"])
        assertEquals("settling keeps what was declined", setOf("z"), settled.declinedTopics)
        assertTrue(SuggestionPlanner.plan(inputs(followUps = listOf(followUp("c", at(5, 10)))), settled).isEmpty())
    }

    /** Opening the app is not a sign that a suggestion was useful, so an untapped one waits its day and then counts as a miss. */
    @Test fun openingTheAppIsNotAHit() {
        val history = SuggestionHistory(deliveries = listOf(SuggestionHistory.Delivery(SuggestionKind.FOLLOW_UP, now - 3 * hourMs, "a")))
        val early = SuggestionPlanner.settle(history, now)
        assertFalse(early.deliveries[0].settled)
        assertNull(early.misses["follow-up"])
        val late = SuggestionPlanner.settle(early, now + 22 * hourMs)
        assertTrue(late.deliveries[0].settled)
        assertEquals(1, late.misses["follow-up"])
    }

    private fun assertWallClock(item: PlannedSuggestion?, z: ZoneId, hour: Int, minute: Int = 0) {
        assertNotNull("missing suggestion", item)
        val t = Instant.ofEpochMilli(item!!.fireAt).atZone(z)
        assertEquals("${item.kind} hour", hour, t.hour)
        assertEquals("${item.kind} minute", minute, t.minute)
    }

    /** DST transition days keep the intended local wall-clock time (America/New_York). */
    private fun runDstScenario(transition: LocalDate) {
        val ny = ZoneId.of("America/New_York")
        fun local(dayOffset: Int, hour: Int, minute: Int = 0) = at(dayOffset, hour, minute, ny, transition)
        fun nyDate(ms: Long) = localDate(ms, ny)
        val start = local(-1, 14)
        fun uses(hour: Int) = listOf(local(-2, hour), local(-4, hour), local(-6, hour))
        val transitionDay = nyDate(local(0, 12))

        // Evening routines clamp to 21:00 on the transition day; the displaced one keeps 21:00 a day later.
        var plan = SuggestionPlanner.plan(
            inputs(now = start, zone = ny, taskUses = mapOf("agenda" to uses(22), "weather" to uses(22)),
                routineCandidates = setOf("agenda", "weather")), SuggestionHistory())
        val routines = kinds(plan, SuggestionKind.MAKE_ROUTINE)
        assertEquals(2, routines.size)
        assertEquals(transitionDay, nyDate(routines[0].fireAt))
        for (r in routines) assertWallClock(r, ny, 21)

        // Early-morning routine clamps to 09:00.
        plan = SuggestionPlanner.plan(
            inputs(now = start, zone = ny, taskUses = mapOf("agenda" to uses(6)), routineCandidates = setOf("agenda")), SuggestionHistory())
        assertWallClock(kinds(plan, SuggestionKind.MAKE_ROUTINE).firstOrNull(), ny, 9)
        assertEquals(transitionDay, nyDate(kinds(plan, SuggestionKind.MAKE_ROUTINE)[0].fireAt))

        // Briefs at 20:00; an early follow-up moves to 09:00 on the transition day.
        val early = followUp("early", local(0, 8))
        plan = SuggestionPlanner.plan(
            inputs(now = start, zone = ny, eventCounts = mapOf(transitionDay to 3), followUps = listOf(early)), SuggestionHistory())
        assertWallClock(kinds(plan, SuggestionKind.TOMORROW_BRIEF).firstOrNull(), ny, 20)
        assertWallClock(kinds(plan, SuggestionKind.FOLLOW_UP).firstOrNull(), ny, 9)
        assertEquals(transitionDay, nyDate(kinds(plan, SuggestionKind.FOLLOW_UP)[0].fireAt))

        // Everything together stays one per day, inside the window, on exact times.
        val counts = (-1..16).associate { nyDate(local(it, 12)) to 3 }
        plan = SuggestionPlanner.plan(
            inputs(now = start, zone = ny, eventCounts = counts, taskUses = mapOf("agenda" to uses(22)),
                routineCandidates = setOf("agenda"), followUps = listOf(early)), SuggestionHistory())
        assertTrue(plan.size > 3)
        assertEquals(plan.size, plan.map { nyDate(it.fireAt) }.toSet().size)
        for (item in plan) {
            val m = minutesOf(item.fireAt, ny)
            assertTrue("${item.kind} at $m", m >= 9 * 60 && m <= 21 * 60)
        }
    }

    @Test fun p22DstFallBackKeepsWallClockTimes() = runDstScenario(LocalDate.of(2026, 11, 1))

    @Test fun p23DstSpringForwardKeepsWallClockTimes() = runDstScenario(LocalDate.of(2027, 3, 14))

    @Test fun planAndHistoryRoundTripThroughJson() {
        val s = PlannedSuggestion(SuggestionKind.MAKE_ROUTINE, at(1, 9), taskId = "agenda", usualHour = 8, usualMinute = 5)
        assertEquals(s, PlannedSuggestion.fromJson(JSONObject(s.toJson().toString())))
        val sparse = PlannedSuggestion(SuggestionKind.FOLLOW_UP, at(5, 11))
        assertEquals(sparse, PlannedSuggestion.fromJson(JSONObject(sparse.toJson().toString())))
        val h = SuggestionHistory(
            deliveries = listOf(SuggestionHistory.Delivery(SuggestionKind.FOLLOW_UP, at(-1, 9), "c1", tapped = true, settled = true),
                SuggestionHistory.Delivery(SuggestionKind.FOLLOW_UP, at(-2, 11))),
            misses = mapOf("follow-up" to 1), pausedUntil = mapOf("follow-up" to now + dayMs))
        assertEquals(h, SuggestionHistory.fromJson(JSONObject(h.toJson().toString())))
        assertEquals(SuggestionHistory(), SuggestionHistory.fromJson(JSONObject("{}")))
    }

    @Test fun markTappedUpdatesOrAdds() {
        val h = SuggestionHistory(deliveries = listOf(SuggestionHistory.Delivery(SuggestionKind.FOLLOW_UP, 10L, "c1")))
        assertTrue(h.markTapped(SuggestionKind.FOLLOW_UP, 10L, "c1").deliveries.single().tapped)
        val added = h.markTapped(SuggestionKind.FOLLOW_UP, 20L, "agenda")
        assertEquals(2, added.deliveries.size)
        assertTrue(added.deliveries[1].tapped)
    }

    @Test fun usualMinutesIsTheMedianLocalTimeOfDay() {
        assertNull(SuggestionPlanner.usualMinutes(emptyList(), zone))
        assertEquals(8 * 60 + 30, SuggestionPlanner.usualMinutes(listOf(at(0, 8, 30)), zone))
        assertEquals(8 * 60, SuggestionPlanner.usualMinutes(listOf(at(-1, 7, 0), at(-2, 8, 0), at(-3, 23, 0)), zone))
        assertEquals(9 * 60, SuggestionPlanner.usualMinutes(listOf(at(-1, 8, 0), at(-2, 10, 0)), zone))
    }

    // B3: settle boundaries.
    @Test fun tappedDeliveryOlderThanADayIsAHitAndResetsTheCount() {
        val history = SuggestionHistory(
            deliveries = listOf(SuggestionHistory.Delivery(SuggestionKind.FOLLOW_UP, now - 30 * hourMs, "web", tapped = true)),
            misses = mapOf("follow-up" to 1))
        val settled = SuggestionPlanner.settle(history, now)
        assertEquals(0, settled.misses["follow-up"])
        assertNull(settled.pausedUntil["follow-up"])
    }

    @Test fun hitBetweenTwoMissesBreaksTheRun() {
        val history = SuggestionHistory(deliveries = listOf(
            SuggestionHistory.Delivery(SuggestionKind.FOLLOW_UP, at(-5, 12), "a"),
            SuggestionHistory.Delivery(SuggestionKind.FOLLOW_UP, at(-4, 12), "b", tapped = true),
            SuggestionHistory.Delivery(SuggestionKind.FOLLOW_UP, at(-3, 12), "c")))
        val settled = SuggestionPlanner.settle(history, now)
        assertEquals(1, settled.misses["follow-up"])
        assertNull(settled.pausedUntil["follow-up"])
    }

    @Test fun onlyAnUntappedRecordedDeliveryIsOpen() {
        val h = SuggestionHistory(deliveries = listOf(
            SuggestionHistory.Delivery(SuggestionKind.TOMORROW_BRIEF, 10L),
            SuggestionHistory.Delivery(SuggestionKind.FOLLOW_UP, 20L, "c1", tapped = true),
        ))
        assertTrue(h.isOpenDelivery(SuggestionKind.TOMORROW_BRIEF, 10L, now = 100L))
        assertFalse("already tapped", h.isOpenDelivery(SuggestionKind.FOLLOW_UP, 20L, now = 100L))
        assertFalse("unknown time", h.isOpenDelivery(SuggestionKind.TOMORROW_BRIEF, 11L, now = 100L))
        assertFalse("wrong kind", h.isOpenDelivery(SuggestionKind.FOLLOW_UP, 10L, now = 100L))
        assertFalse("nothing delivered", SuggestionHistory().isOpenDelivery(SuggestionKind.TOMORROW_BRIEF, 10L, now = 100L))
        assertFalse("a tap closes it", h.markTapped(SuggestionKind.TOMORROW_BRIEF, 10L, null).isOpenDelivery(SuggestionKind.TOMORROW_BRIEF, 10L, now = 100L))
    }

    @Test fun aDeliveryLinkClosesFortyEightHoursAfterItFired() {
        val fired = at(0, 20)
        val h = SuggestionHistory(deliveries = listOf(SuggestionHistory.Delivery(SuggestionKind.TOMORROW_BRIEF, fired)))
        assertTrue(h.isOpenDelivery(SuggestionKind.TOMORROW_BRIEF, fired, now = fired + 47 * hourMs))
        assertTrue("exactly 48 h", h.isOpenDelivery(SuggestionKind.TOMORROW_BRIEF, fired, now = fired + 48 * hourMs))
        assertFalse(h.isOpenDelivery(SuggestionKind.TOMORROW_BRIEF, fired, now = fired + 48 * hourMs + 1))
        assertFalse(h.isOpenDelivery(SuggestionKind.TOMORROW_BRIEF, fired, now = fired + 30 * dayMs))
    }
}
