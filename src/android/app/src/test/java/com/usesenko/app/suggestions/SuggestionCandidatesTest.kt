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
}
