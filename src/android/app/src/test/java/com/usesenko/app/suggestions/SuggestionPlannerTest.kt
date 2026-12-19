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
        lastChat: LastChat? = null,
        lastUse: Long? = null,
        tryThisCandidates: List<String> = emptyList(),
    ) = SuggestionInputs(now, zone, enabled, eventCounts, taskUses, routineCandidates, lastChat, lastUse ?: now, tryThisCandidates)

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

    @Test fun p9PickUpTwentyFourHoursAfterLastMessage() {
        val chat = LastChat("c1", "Trip plan", at(0, 12), true)
        val plan = SuggestionPlanner.plan(inputs(lastChat = chat), SuggestionHistory())
        assertEquals(1, plan.size)
        assertEquals(SuggestionKind.PICK_UP, plan[0].kind)
        assertEquals(at(1, 12), plan[0].fireAt)
        assertEquals("c1", plan[0].sessionId)
        assertEquals("Trip plan", plan[0].sessionTitle)
    }

    @Test fun p10PickUpLateAtNightMovesToMorning() {
        val chat = LastChat("c1", "T", at(-1, 23, 30), true)
        val plan = SuggestionPlanner.plan(inputs(lastChat = chat), SuggestionHistory())
        assertEquals(at(1, 9), kinds(plan, SuggestionKind.PICK_UP).firstOrNull()?.fireAt)
    }

    @Test fun p11ChatNotEndedOpenGetsNoPickUp() {
        val chat = LastChat("c1", "T", at(0, 12), false)
        val plan = SuggestionPlanner.plan(inputs(lastChat = chat), SuggestionHistory())
        assertTrue(kinds(plan, SuggestionKind.PICK_UP).isEmpty())
    }

    @Test fun p12TryThisSchedulesNextDayFirstAndEveryFiveDaysAfter() {
        val initial = SuggestionPlanner.plan(inputs(tryThisCandidates = listOf("agenda", "weather", "web")), SuggestionHistory())
        assertEquals(2, initial.size)
        assertEquals(SuggestionKind.TRY_THIS, initial[0].kind)
        assertEquals(at(1, 11), initial[0].fireAt)
        assertEquals("agenda", initial[0].taskId)
        assertEquals(at(6, 11), initial[1].fireAt)
        assertEquals("weather", initial[1].taskId)

        val history = SuggestionHistory(deliveries = listOf(
            SuggestionHistory.Delivery(SuggestionKind.TRY_THIS, at(-2, 11), "agenda", tapped = true, settled = true)))
        val ongoing = SuggestionPlanner.plan(inputs(tryThisCandidates = listOf("weather", "web")), history)
        assertEquals(2, ongoing.size)
        assertEquals(at(3, 11), ongoing[0].fireAt)
        assertEquals("weather", ongoing[0].taskId)
        assertEquals(at(10, 11), ongoing[1].fireAt)
        assertEquals("web", ongoing[1].taskId)
    }

    @Test fun tryThisOverdueAnchorClampsToNextElevenAm() {
        val morning = at(0, 9)
        val morningPlan = SuggestionPlanner.plan(
            inputs(now = morning, lastUse = at(-4, 10), tryThisCandidates = listOf("web")), SuggestionHistory())
        assertEquals(listOf(at(0, 11)), kinds(morningPlan, SuggestionKind.TRY_THIS).map { it.fireAt })

        val afternoonPlan = SuggestionPlanner.plan(
            inputs(now = now, lastUse = at(-4, 10), tryThisCandidates = listOf("web")), SuggestionHistory())
        assertEquals(listOf(at(1, 11)), kinds(afternoonPlan, SuggestionKind.TRY_THIS).map { it.fireAt })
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

    @Test fun p14BriefAndTryThisBothPresent() {
        val plan = SuggestionPlanner.plan(
            inputs(eventCounts = mapOf(dayStart(1) to 3), tryThisCandidates = listOf("agenda")), SuggestionHistory())
        assertEquals(at(0, 20), kinds(plan, SuggestionKind.TOMORROW_BRIEF).firstOrNull()?.fireAt)
        assertEquals(at(1, 11), kinds(plan, SuggestionKind.TRY_THIS).firstOrNull()?.fireAt)
    }

    @Test fun p15DisabledKindIsSkippedOthersUnaffected() {
        val plan = SuggestionPlanner.plan(
            inputs(enabled = setOf(SuggestionKind.TRY_THIS), eventCounts = mapOf(dayStart(1) to 3), tryThisCandidates = listOf("agenda")),
            SuggestionHistory())
        assertTrue(kinds(plan, SuggestionKind.TOMORROW_BRIEF).isEmpty())
        assertEquals(1, kinds(plan, SuggestionKind.TRY_THIS).size)
    }

    @Test fun p16TwoMissesPauseKindForThirtyDays() {
        val history = SuggestionHistory(deliveries = listOf(
            SuggestionHistory.Delivery(SuggestionKind.TRY_THIS, at(-10, 11), "agenda"),
            SuggestionHistory.Delivery(SuggestionKind.TRY_THIS, at(-3, 11), "weather")))
        val settled = SuggestionPlanner.settle(history, now)
        assertEquals(now + 30 * dayMs, settled.pausedUntil["try-this"])
        assertEquals(0, settled.misses["try-this"] ?: 0)
        assertTrue(settled.deliveries.all { it.settled })
        val plan = SuggestionPlanner.plan(inputs(tryThisCandidates = listOf("agenda", "weather")), settled)
        assertTrue(plan.isEmpty())
    }

    @Test fun p17RecentUntappedDeliveryIsNotAMiss() {
        val history = SuggestionHistory(deliveries = listOf(
            SuggestionHistory.Delivery(SuggestionKind.PICK_UP, now - 3 * hourMs, "c1")))
        val settled = SuggestionPlanner.settle(history, now)
        assertEquals(0, settled.misses["pick-up"] ?: 0)
        assertNull(settled.pausedUntil["pick-up"])
    }

    @Test fun p18PastEightPmSkipsTodaysBrief() {
        val late = at(0, 20, 30)
        val plan = SuggestionPlanner.plan(inputs(now = late, eventCounts = mapOf(dayStart(1) to 3)), SuggestionHistory())
        assertTrue(plan.none { localDate(it.fireAt) == localDate(late) })
    }

    @Test fun p19OnePerDayAndInsideWindow() {
        val counts = (0..15).associate { dayStart(it) to 3 }
        val chat = LastChat("c1", "T", at(0, 12), true)
        val plan = SuggestionPlanner.plan(
            inputs(eventCounts = counts, taskUses = mapOf("agenda" to threeUses(8), "weather" to threeUses(22)),
                routineCandidates = setOf("agenda", "weather"), lastChat = chat, tryThisCandidates = listOf("web", "research")),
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

    @Test fun p20OverduePickUpMovesIntoWindowAfterNow() {
        val chat = LastChat("c1", "T", now - 30 * hourMs, true)
        val plan = SuggestionPlanner.plan(inputs(lastChat = chat), SuggestionHistory())
        assertEquals(1, plan.size)
        assertEquals(SuggestionKind.PICK_UP, plan[0].kind)
        assertEquals(now + hourMs, plan[0].fireAt)
        assertTrue(plan[0].fireAt > now)
        assertTrue(plan[0].fireAt <= chat.lastMessageAt + 3 * dayMs)
    }

    @Test fun p21OverduePickUpLateEveningWaitsForTomorrowMorning() {
        val late = at(0, 21, 30)
        val chat = LastChat("c1", "T", late - 30 * hourMs, true)
        val plan = SuggestionPlanner.plan(inputs(now = late, lastChat = chat), SuggestionHistory())
        assertEquals(at(1, 9), plan.firstOrNull()?.fireAt)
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

        // try-this lands on the transition day at 11:00 (both initial opt-in and post-delivery cadence).
        plan = SuggestionPlanner.plan(
            inputs(now = start, zone = ny, lastUse = start, tryThisCandidates = listOf("agenda", "weather")), SuggestionHistory())
        val tries = kinds(plan, SuggestionKind.TRY_THIS)
        assertEquals(2, tries.size)
        assertEquals(transitionDay, nyDate(tries[0].fireAt))
        for (t in tries) assertWallClock(t, ny, 11)

        val priorTry = SuggestionHistory(deliveries = listOf(
            SuggestionHistory.Delivery(SuggestionKind.TRY_THIS, local(-5, 11), "web", tapped = true, settled = true)))
        plan = SuggestionPlanner.plan(
            inputs(now = start, zone = ny, lastUse = start, tryThisCandidates = listOf("agenda", "weather")), priorTry)
        val recurringTries = kinds(plan, SuggestionKind.TRY_THIS)
        assertEquals(2, recurringTries.size)
        assertEquals(transitionDay, nyDate(recurringTries[0].fireAt))
        for (t in recurringTries) assertWallClock(t, ny, 11)

        // Briefs at 20:00; pick-up moved to 09:00 on the transition day (24 h is elapsed time).
        val chat = LastChat("c1", "T", local(-1, 8), true)
        plan = SuggestionPlanner.plan(
            inputs(now = start, zone = ny, eventCounts = mapOf(transitionDay to 3), lastChat = chat), SuggestionHistory())
        assertWallClock(kinds(plan, SuggestionKind.TOMORROW_BRIEF).firstOrNull(), ny, 20)
        assertWallClock(kinds(plan, SuggestionKind.PICK_UP).firstOrNull(), ny, 9)
        assertEquals(transitionDay, nyDate(kinds(plan, SuggestionKind.PICK_UP)[0].fireAt))

        // Everything together stays one per day, inside the window, on exact times.
        val counts = (-1..16).associate { nyDate(local(it, 12)) to 3 }
        plan = SuggestionPlanner.plan(
            inputs(now = start, zone = ny, eventCounts = counts, taskUses = mapOf("agenda" to uses(22)),
                routineCandidates = setOf("agenda"), lastChat = chat, lastUse = start,
                tryThisCandidates = listOf("web", "research")), SuggestionHistory())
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
        val sparse = PlannedSuggestion(SuggestionKind.TRY_THIS, at(5, 11))
        assertEquals(sparse, PlannedSuggestion.fromJson(JSONObject(sparse.toJson().toString())))
        val h = SuggestionHistory(
            deliveries = listOf(SuggestionHistory.Delivery(SuggestionKind.PICK_UP, at(-1, 9), "c1", tapped = true, settled = true),
                SuggestionHistory.Delivery(SuggestionKind.TRY_THIS, at(-2, 11))),
            misses = mapOf("try-this" to 1), pausedUntil = mapOf("pick-up" to now + dayMs))
        assertEquals(h, SuggestionHistory.fromJson(JSONObject(h.toJson().toString())))
        assertEquals(SuggestionHistory(), SuggestionHistory.fromJson(JSONObject("{}")))
    }

    @Test fun markTappedUpdatesOrAdds() {
        val h = SuggestionHistory(deliveries = listOf(SuggestionHistory.Delivery(SuggestionKind.PICK_UP, 10L, "c1")))
        assertTrue(h.markTapped(SuggestionKind.PICK_UP, 10L, "c1").deliveries.single().tapped)
        val added = h.markTapped(SuggestionKind.TRY_THIS, 20L, "agenda")
        assertEquals(2, added.deliveries.size)
        assertTrue(added.deliveries[1].tapped)
    }

    @Test fun usualMinutesIsTheMedianLocalTimeOfDay() {
        assertNull(SuggestionPlanner.usualMinutes(emptyList(), zone))
        assertEquals(8 * 60 + 30, SuggestionPlanner.usualMinutes(listOf(at(0, 8, 30)), zone))
        assertEquals(8 * 60, SuggestionPlanner.usualMinutes(listOf(at(-1, 7, 0), at(-2, 8, 0), at(-3, 23, 0)), zone))
        assertEquals(9 * 60, SuggestionPlanner.usualMinutes(listOf(at(-1, 8, 0), at(-2, 10, 0)), zone))
    }

    // B1: one per day holds across replans.
    @Test fun deliveryEarlierTodayLeavesTodayEmpty() {
        val history = SuggestionHistory(deliveries = listOf(SuggestionHistory.Delivery(SuggestionKind.TRY_THIS, at(0, 11), "web")))
        val chat = LastChat("c1", "T", now - 30 * hourMs, true)
        val plan = SuggestionPlanner.plan(inputs(eventCounts = mapOf(dayStart(1) to 3), lastChat = chat), history)
        assertTrue(plan.none { localDate(it.fireAt) == today })
        assertTrue("today's brief is dropped, not moved", kinds(plan, SuggestionKind.TOMORROW_BRIEF).isEmpty())
        assertEquals("the pick-up moves to tomorrow", at(1, 15), kinds(plan, SuggestionKind.PICK_UP).firstOrNull()?.fireAt)
    }

    // B3: settle boundaries.
    @Test fun tappedDeliveryOlderThanADayIsAHitAndResetsTheCount() {
        val history = SuggestionHistory(
            deliveries = listOf(SuggestionHistory.Delivery(SuggestionKind.TRY_THIS, now - 30 * hourMs, "web", tapped = true)),
            misses = mapOf("try-this" to 1))
        val settled = SuggestionPlanner.settle(history, now)
        assertEquals(0, settled.misses["try-this"])
        assertNull(settled.pausedUntil["try-this"])
    }

    @Test fun hitBetweenTwoMissesBreaksTheRun() {
        val history = SuggestionHistory(deliveries = listOf(
            SuggestionHistory.Delivery(SuggestionKind.PICK_UP, at(-5, 12), "a"),
            SuggestionHistory.Delivery(SuggestionKind.PICK_UP, at(-4, 12), "b", tapped = true),
            SuggestionHistory.Delivery(SuggestionKind.PICK_UP, at(-3, 12), "c")))
        val settled = SuggestionPlanner.settle(history, now)
        assertEquals(1, settled.misses["pick-up"])
        assertNull(settled.pausedUntil["pick-up"])
    }

    @Test fun untappedDeliveryExactlyADayOldIsAHit() {
        val history = SuggestionHistory(
            deliveries = listOf(SuggestionHistory.Delivery(SuggestionKind.MAKE_ROUTINE, now - 24 * hourMs, "agenda")),
            misses = mapOf("make-routine" to 1))
        val settled = SuggestionPlanner.settle(history, now)
        assertEquals(0, settled.misses["make-routine"])
        assertNull(settled.pausedUntil["make-routine"])
    }

    // B4: displacement.
    @Test fun displacedTryThisSlidesToNextFreeDay() {
        // Day 1 holds both a brief (day 2 is busy) and the first try-this; the try-this slides to day 2.
        val plan = SuggestionPlanner.plan(
            inputs(eventCounts = mapOf(dayStart(2) to 3), tryThisCandidates = listOf("web", "research")), SuggestionHistory())
        assertEquals(listOf(at(1, 20)), kinds(plan, SuggestionKind.TOMORROW_BRIEF).map { it.fireAt })
        assertEquals(listOf(at(2, 11), at(6, 11)), kinds(plan, SuggestionKind.TRY_THIS).map { it.fireAt })
        assertEquals(listOf("web", "research"), kinds(plan, SuggestionKind.TRY_THIS).map { it.taskId })
    }

    @Test fun displacedPickUpMovesToTheNextFreeDay() {
        val chat = LastChat("c1", "T", at(0, 12), true)
        val plan = SuggestionPlanner.plan(inputs(eventCounts = mapOf(dayStart(2) to 3), lastChat = chat), SuggestionHistory())
        assertEquals(listOf(at(1, 20)), kinds(plan, SuggestionKind.TOMORROW_BRIEF).map { it.fireAt })
        assertEquals(listOf(at(2, 12)), kinds(plan, SuggestionKind.PICK_UP).map { it.fireAt })
    }

    @Test fun pickUpDisplacedPastItsThreeDaysIsDropped() {
        // Briefs hold days 1 and 2; the routine they push moves to day 3 and outranks the pick-up there.
        // The pick-up (valid until day 3 12:00) would need day 4.
        val chat = LastChat("c1", "T", at(0, 12), true)
        val plan = SuggestionPlanner.plan(
            inputs(eventCounts = mapOf(dayStart(2) to 3, dayStart(3) to 3), taskUses = mapOf("agenda" to threeUses(8)),
                routineCandidates = setOf("agenda"), lastChat = chat),
            SuggestionHistory())
        assertEquals(listOf(at(1, 20), at(2, 20)), kinds(plan, SuggestionKind.TOMORROW_BRIEF).map { it.fireAt })
        assertEquals(listOf(at(3, 9)), kinds(plan, SuggestionKind.MAKE_ROUTINE).map { it.fireAt })
        assertTrue(kinds(plan, SuggestionKind.PICK_UP).isEmpty())
    }

    @Test fun onlyAnUntappedRecordedDeliveryIsOpen() {
        val h = SuggestionHistory(deliveries = listOf(
            SuggestionHistory.Delivery(SuggestionKind.TOMORROW_BRIEF, 10L),
            SuggestionHistory.Delivery(SuggestionKind.PICK_UP, 20L, "c1", tapped = true),
        ))
        assertTrue(h.isOpenDelivery(SuggestionKind.TOMORROW_BRIEF, 10L, now = 100L))
        assertFalse("already tapped", h.isOpenDelivery(SuggestionKind.PICK_UP, 20L, now = 100L))
        assertFalse("unknown time", h.isOpenDelivery(SuggestionKind.TOMORROW_BRIEF, 11L, now = 100L))
        assertFalse("wrong kind", h.isOpenDelivery(SuggestionKind.TRY_THIS, 10L, now = 100L))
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
