package com.usesenko.app.ui.chat

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class WarmPromptPartTest {
    private val quiet = WarmPromptPart.QUIET_MS

    @Test fun keepsItsTextWhileTheChatIsBusyAndRebuildsAfterAQuietTime() {
        val part = WarmPromptPart()
        assertEquals("one", part.value("a", 1_000) { "one" })
        // Each use within the quiet time keeps the text and restarts the wait.
        assertEquals("one", part.value("a", 1_000 + 200_000) { "two" })
        assertEquals("one", part.value("a", 1_000 + 450_000) { "two" })
        assertEquals("two", part.value("a", 1_000 + 450_000 + quiet) { "two" })
    }

    @Test fun aClockThatWentBackwardsRebuilds() {
        val part = WarmPromptPart()
        assertEquals("one", part.value("a", 5_000) { "one" })
        assertEquals("two", part.value("a", 4_000) { "two" })
    }

    @Test fun noTextIsKeptLikeAnyOther() {
        val part = WarmPromptPart()
        assertNull(part.value("a", 1_000) { null })
        assertNull(part.value("a", 2_000) { "late" })
    }

    @Test fun anotherChatGetsItsOwnText() {
        val part = WarmPromptPart()
        assertEquals("one", part.value("a", 1_000) { "one" })
        assertEquals("two", part.value("b", 2_000) { "two" })
        assertEquals("two", part.value("b", 3_000) { "three" })
    }
}
