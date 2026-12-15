package com.usesenko.app.suggestions

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Test

class SuggestionCandidatesTest {
    private val use = listOf(1_800_000_000_000L)
    private val prompts = mapOf(
        "agenda" to "Show my upcoming calendar events for today.",
        "weather" to "Check the weather at my location.",
        "rewrite" to "Ask me for a message and the tone I want, then prepare a revised draft.",
        "device" to "Check available device information, including battery and storage if supported.",
        "web" to "Summarize a link.", "research" to "Research a topic.", "flappy" to "Build a game.",
        "translate" to "Translate text.",
    )
    private val all: (TaskAccess) -> Boolean = { true }

    private fun routines(
        uses: Map<String, List<Long>>, routinePrompts: Set<String> = emptySet(), granted: (TaskAccess) -> Boolean = all,
    ) = SuggestionCandidates.routines(uses, prompts, routinePrompts, granted)

    @Test fun routineCandidateIsUsedUnattendedPresentAndGranted() {
        assertEquals(setOf("agenda", "device"), routines(mapOf("agenda" to use, "device" to use)))
    }

    @Test fun attendedTaskIsNoRoutineCandidate() {
        assertEquals(emptySet<String>(), routines(mapOf("rewrite" to use)))
    }

    @Test fun unusedOrMissingTaskIsNoRoutineCandidate() {
        assertEquals(emptySet<String>(), routines(mapOf("agenda" to emptyList())))
        assertEquals("no such task in the list", emptySet<String>(), routines(mapOf("location" to use)))
    }

    @Test fun taskWithAnExistingRoutineIsNoCandidate() {
        assertEquals(setOf("device"), routines(mapOf("agenda" to use, "device" to use), routinePrompts = setOf(prompts.getValue("agenda"))))
    }

    @Test fun routineCandidateNeedsItsAccessGranted() {
        assertEquals(
            setOf("weather", "device"),
            routines(mapOf("agenda" to use, "weather" to use, "device" to use), granted = { it != TaskAccess.CALENDAR }),
        )
    }

    private fun tryThis(
        known: Set<String> = prompts.keys, everUsed: Set<String> = emptySet(),
        history: SuggestionHistory = SuggestionHistory(), granted: (TaskAccess) -> Boolean = all,
    ) = SuggestionCandidates.tryThis(known, everUsed, history, granted)

    @Test fun tryThisFollowsTheOrderAndSkipsMissingTasks() {
        assertEquals(listOf("agenda", "weather", "web", "research", "flappy", "translate", "rewrite"), tryThis())
        assertEquals(listOf("web", "rewrite"), tryThis(known = setOf("rewrite", "web")))
    }

    @Test fun tryThisSkipsTasksWithoutAccessAndUsedTasks() {
        assertEquals(
            listOf("research", "flappy", "translate", "rewrite"),
            tryThis(everUsed = setOf("agenda", "web"), granted = { it != TaskAccess.LOCATION }),
        )
    }

    @Test fun tryThisSkipsTasksOfferedBefore() {
        val history = SuggestionHistory(
            deliveries = listOf(
                SuggestionHistory.Delivery(SuggestionKind.TRY_THIS, 1_799_000_000_000L, key = "agenda"),
                SuggestionHistory.Delivery(SuggestionKind.MAKE_ROUTINE, 1_799_100_000_000L, key = "weather"),
                SuggestionHistory.Delivery(SuggestionKind.TRY_THIS, 1_799_200_000_000L, key = null),
            ),
        )
        assertEquals("weather", tryThis(history = history).first())
        assertFalse("agenda" in tryThis(history = history))
    }

    @Test fun tryThisDeliveryIsKeyedByItsTask() {
        assertEquals("web", SuggestionHistory.deliveryKey(SuggestionKind.TRY_THIS, "web", null))
        assertEquals("agenda", SuggestionHistory.deliveryKey(SuggestionKind.MAKE_ROUTINE, "agenda", null))
        assertEquals("s1", SuggestionHistory.deliveryKey(SuggestionKind.PICK_UP, null, "s1"))
        assertNull(SuggestionHistory.deliveryKey(SuggestionKind.TOMORROW_BRIEF, "x", "y"))
    }
}
