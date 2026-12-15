package com.usesenko.app.ui.chat

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * max_tokens must leave the prompt room in the window. Pins the request a
 * 32K-window provider refused with "prompt (17227 tokens) + max tokens (16384)
 * exceeds the context (32768)": the clamp used the previous call's reported
 * input, which this turn's new messages had already outgrown, and left no
 * margin for the count being an estimate.
 */
class OutputTokenBudgetTest {

    @Test
    fun leavesRoomForThePromptAndItsEstimateError() {
        val fitted = OutputTokenBudget.maxTokens(cap = 16_384, window = 32_768) { 17_227 }
        assertTrue(fitted + 17_227 <= 32_768)
        assertEquals(32_768 - 17_227 - 17_227 / 8, fitted)
    }

    @Test
    fun theCapStandsFarFromTheWindow() {
        assertEquals(16_384, OutputTokenBudget.maxTokens(cap = 16_384, window = 200_000) { 17_227 })
        assertEquals(4_096, OutputTokenBudget.maxTokens(cap = 4_096, window = 128_000) { 10 })
    }

    @Test
    fun aFullWindowStillAsksForTheFloorAndASmallerCapWins() {
        assertEquals(1_024, OutputTokenBudget.maxTokens(cap = 8_000, window = 9_000) { 8_500 })
        assertEquals(32, OutputTokenBudget.maxTokens(cap = 32, window = 50_000) { 300_000 })
    }

    @Test
    fun noWindowReturnsTheCapWithoutAskingForThePrompt() {
        for (window in listOf(-5, 0)) {
            var asked = false
            assertEquals(1_024, OutputTokenBudget.maxTokens(cap = 1_024, window = window) { asked = true; 0 })
            assertFalse(asked)
        }
    }
}
