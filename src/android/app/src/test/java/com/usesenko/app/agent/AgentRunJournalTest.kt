package com.usesenko.app.agent

import java.nio.file.Files
import org.junit.Assert.*
import org.junit.Test

class AgentRunJournalTest {
    private fun fixture(test: (java.io.File) -> Unit) {
        val dir = Files.createTempDirectory("senko-run-test").toFile()
        try { test(dir) } finally { dir.deleteRecursively() }
    }
    @Test fun completedWriteIsReusedAfterInterruptionWithSameRunId() = fixture { dir ->
        val run = AgentRunJournal(dir, "chat-a", false)
        run.beginTool("tool-1", "shell_execute", """{"command":"create-event","tool_title":"Calendar"}""")
        run.completeTool("tool-1", "Created event 42", true)
        run.checkpoint("Your event is ready")
        val resumed = AgentRunJournal(dir, "chat-a", true)
        assertEquals(run.record.id, resumed.record.id)
        assertEquals("Your event is ready", resumed.record.partialResponse)
        val receipt = resumed.beginTool("new-tool-id", "shell_execute", """{"tool_title":"Calendar","command":"create-event"}""")
        assertEquals("Created event 42", receipt?.output)
        assertEquals(1, resumed.completedSteps)
    }
    @Test fun uncertainWriteAndNewShellAreBlockedOnResume() = fixture { dir ->
        val run = AgentRunJournal(dir, "chat-a", false)
        run.beginTool("t", "shell_execute", """{"command":"create-reminder"}""")
        val resumed = AgentRunJournal(dir, "chat-a", true)
        assertThrows(IllegalStateException::class.java) { resumed.beginTool("t", "shell_execute", """{"command":"create-reminder"}""") }
        assertThrows(IllegalStateException::class.java) { resumed.beginTool("other", "shell_execute", """{"command":"different-command"}""") }
        assertEquals(0, resumed.completedSteps)
    }
    @Test fun corruptReceiptFailsClosedButExplicitNewTaskGetsNewRun() = fixture { dir ->
        val run = AgentRunJournal(dir, "chat-a", false)
        dir.listFiles()!!.first { it.name.startsWith("session-") }.writeText("broken")
        val resumed = AgentRunJournal(dir, "chat-a", true)
        assertThrows(IllegalStateException::class.java) { resumed.beginTool("t", "shell_execute", "{}") }
        val fresh = AgentRunJournal(dir, "chat-a", false)
        assertNotEquals(run.record.id, fresh.record.id)
        assertNull(fresh.beginTool("t", "shell_execute", "{}"))
    }
    @Test fun sessionsAreIsolatedAndCancellationKeepsPartialResults() = fixture { dir ->
        val run = AgentRunJournal(dir, "chat-a", false)
        run.finish("cancelled", "Partial answer")
        val other = AgentRunJournal(dir, "chat-b", true)
        assertFalse(other.recovered)
        assertNull(other.beginTool("t", "shell_execute", "{}"))
        assertEquals("Partial answer", AgentRunJournal(dir, "chat-a", true).record.partialResponse)
    }
    @Test fun lateCleanupCannotReplaceNewerRun() = fixture { dir ->
        val old = AgentRunJournal(dir, "chat-a", false)
        val fresh = AgentRunJournal(dir, "chat-a", false)
        old.finish("cancelled", "Old answer")
        assertEquals(fresh.record.id, AgentRunJournal(dir, "chat-a", true).record.id)
    }
    @Test fun stoppedRunCannotDispatchOrCertifyAnotherTool() = fixture { dir ->
        val run = AgentRunJournal(dir, "chat-a", false)
        run.beginTool("t", "shell_execute", "{}")
        run.finish("cancelled", "Partial")
        run.completeTool("t", "unknown outcome", true)
        assertEquals(0, run.completedSteps)
        assertThrows(IllegalStateException::class.java) { run.beginTool("next", "shell_execute", "{}") }
    }

}
