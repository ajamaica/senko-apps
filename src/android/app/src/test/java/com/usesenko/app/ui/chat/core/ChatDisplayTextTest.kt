package com.usesenko.app.ui.chat.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class ChatDisplayTextTest {

    @Test
    fun `reminders vanish with their surrounding whitespace, across lines`() {
        assertEquals("ab", ChatDisplayText.withoutReminders("a \n<system-reminder>x\ny</system-reminder>\n b"))
        assertEquals("", ChatDisplayText.withoutReminders("<system-reminder>1</system-reminder><system-reminder>2</system-reminder>"))
    }

    @Test
    fun `text without reminders is returned as is`() {
        val s = "nothing here"
        assertSame(s, ChatDisplayText.withoutReminders(s))
    }

    @Test
    fun `an unclosed reminder is left alone`() {
        assertEquals("a <system-reminder>open", ChatDisplayText.withoutReminders("a <system-reminder>open"))
    }

    @Test
    fun `only the first attached-files inventory is removed`() {
        val one = "<user-attached-files>1</user-attached-files>"
        assertEquals("a b$one", ChatDisplayText.withoutAttachedFiles("a ${one}b$one"))
        assertTrue(ChatDisplayText.hasAttachedFiles(one))
        assertFalse(ChatDisplayText.hasAttachedFiles("none"))
    }

    @Test
    fun `bubble text trims only when something was removed`() {
        assertEquals("  keep  ", ChatDisplayText.forBubble("  keep  "))
        assertEquals("keep", ChatDisplayText.forBubble("  keep <system-reminder>r</system-reminder>"))
        assertEquals("cap", ChatDisplayText.forBubble("cap\n<user-attached-files>f</user-attached-files>\n"))
    }
}
