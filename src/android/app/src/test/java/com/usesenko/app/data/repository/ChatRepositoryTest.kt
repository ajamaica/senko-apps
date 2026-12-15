package com.usesenko.app.data.repository

import org.junit.Assert.assertEquals
import org.junit.Test

/** Reminder blocks the app injects are removed from stored text; everything else is left as it was. */
class ChatRepositoryTest {
    private fun reminder(body: String) = "<system-reminder>$body</system-reminder>"

    @Test fun reminderBlocksAreRemoved() {
        val multiLine = listOf(
            "User asked a question",
            "<system-reminder>",
            "The task tools have not been used recently.",
            "Never mention this reminder to the user.",
            "</system-reminder>",
            "keep this content",
        ).joinToString("\n")

        val cases = listOf(
            "Hello ${reminder("do this thing")} world" to "Hello  world",
            multiLine to "User asked a question\n\nkeep this content",
            reminder("nothing else here") to "",
            "a${reminder("x")}b${reminder("y")}c" to "abc",
        )
        for ((input, expected) in cases) assertEquals(input, expected, ChatRepository.stripSystemReminders(input))
    }

    @Test fun textWithoutRemindersIsUnchanged() {
        for (input in listOf("Hello world, how are you today?", "# Heading\n**bold** and `code` and a [link](https://example.com)")) {
            assertEquals(input, ChatRepository.stripSystemReminders(input))
        }
    }
}
