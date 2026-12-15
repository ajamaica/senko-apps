package com.usesenko.app.ui.chat

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * A record is tagged with the session of the run that printed it, taken once when the command
 * starts, not the chat's session when output arrives (it can change while a long command runs).
 * Read from the source: the shell tool's record offers name only the run's captured session.
 */
class ShellRecordSessionTest {
    private val source = File("src/main/java/com/usesenko/app/ui/chat/ChatShellTool.kt").readLines()

    @Test fun recordsAreOfferedWithTheRunsSession() {
        val offers = source.filter { "SenkoOpenUrlBroker.offer(" in it }
        assertEquals(2, offers.size)
        for (line in offers) assertTrue(line.trim(), line.contains("offer(it, runSession)"))
        val capture = source.indexOfFirst { "val session = activeSessionId" in it }
        assertTrue("the run's session is taken when the command starts", capture >= 0)
        assertTrue(source.none { "currentSessionId" in it || ("activeSessionId" in it && "val session = activeSessionId" !in it) })
    }
}
