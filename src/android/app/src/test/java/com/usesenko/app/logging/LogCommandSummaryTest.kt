package com.usesenko.app.logging

import com.usesenko.app.util.SecretRedaction
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** What a log line says about a command put into the terminal. Made-up values only. */
class LogCommandSummaryTest {
    private val mask = SecretRedaction.MASK

    @Test fun aCommandIsLoggedAsItsFirstWordAndItsLength() {
        val command = "curl -H 'Authorization: Bearer made-up-token' https://api.stub.invalid/v1/made-up"
        assertEquals("curl (${command.length} chars)", SecretRedaction.commandSummary(command))
        assertEquals("ls (2 chars)", SecretRedaction.commandSummary("ls"))
        assertEquals("git (12 chars)", SecretRedaction.commandSummary("  git status"))
        assertEquals("(empty) (0 chars)", SecretRedaction.commandSummary(""))
        assertEquals("(empty) (3 chars)", SecretRedaction.commandSummary(" \n "))
    }

    @Test fun aFirstWordThatCarriesASecretLosesIt() {
        assertEquals("API_KEY=$mask (34 chars)", SecretRedaction.commandSummary("API_KEY=made-up-key-000 ./run.sh x"))
        val address = SecretRedaction.commandSummary("https://made-up-user:made-up-pass@host.stub.invalid/x?t=made-up")
        for (secret in listOf("made-up-user", "made-up-pass", "t=made-up")) assertFalse(address, address.contains(secret))
    }

    @Test fun aVeryLongFirstWordIsCut() {
        val shown = SecretRedaction.commandSummary("a".repeat(500) + " b")
        assertEquals("a".repeat(SecretRedaction.COMMAND_WORD_MAX) + " (502 chars)", shown)
    }

    @Test fun theTerminalPrefillLogLineUsesTheSummary() {
        val lines = LogSources.logLines("ui/chat/ChatToolDetailUI.kt")
        assertTrue(lines.none { "tap.command.take(" in it })
        assertTrue(lines.any { "SecretRedaction.commandSummary(tap.command)" in it })
    }
}
