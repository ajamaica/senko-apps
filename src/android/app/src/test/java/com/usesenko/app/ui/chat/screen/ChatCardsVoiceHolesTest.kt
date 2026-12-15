package com.usesenko.app.ui.chat.screen

import com.usesenko.app.ui.chat.blocks.choices.ChoicesLayout
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * Pins what the holes of docs/cleanroom/android/chat-cards-voice-holes.md must keep. Most of their
 * logic runs inside composables, which JVM tests cannot run; the device comparison covers that.
 * Written against the code before the cut; it must pass unchanged after the fill.
 */
class ChatCardsVoiceHolesTest {

    @Test
    fun `hole 101 choice rows are 48 dp tall`() {
        assertEquals(48, ChoicesLayout.ROW_HEIGHT)
    }

    /**
     * Hole 105. The panel's first launch creates the default Voice Input group before the default
     * Voice Output group, so on a fresh setup Model Groups lists Voice Input above Voice Output (each
     * creation appends; see ProviderRepositoryDefaultGroupsTest). The calls run in a LaunchedEffect the
     * JVM cannot compose, so this reads the panel source for the order of the two repository calls.
     */
    @Test
    fun `hole 105 the voice input group is created before the voice output group`() {
        val panel = File("src/main/java/com/usesenko/app/ui/chat/voice/InlineVoiceInputPanel.kt")
        assertTrue("panel source not found (cwd=${File(".").absolutePath})", panel.isFile)
        val code = panel.readLines().map { it.substringBefore("//") }.joinToString("\n")
        val input = code.indexOf("ensureDefaultVoiceInputGroup(")
        val output = code.indexOf("ensureDefaultVoiceOutputGroup(")
        assertTrue("both default voice groups are ensured", input >= 0 && output >= 0)
        assertTrue("Voice Input is created before Voice Output", input < output)
    }
}
