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
    @Test fun aRunInProgressAddsOneLineForEachStepAndEndsAsOneRecord() = fixture { dir ->
        val run = AgentRunJournal(dir, "chat-a", false)
        val file = dir.listFiles()!!.single()
        assertEquals(1, file.readLines().size)
        run.checkpoint("One")
        run.beginTool("t", "shell_execute", """{"command":"ls"}""")
        run.completeTool("t", "a.txt", true)
        run.checkpoint("One two")
        run.checkpoint("One two")
        assertEquals(5, file.readLines().size)
        val during = AgentRunJournal.read(file)!!
        assertEquals(run.record, during)
        assertEquals("One two", during.partialResponse)
        assertEquals("a.txt", during.receipts.getValue("t").output)
        run.finish("completed", "One two three")
        assertEquals(1, file.readLines().size)
        assertEquals(run.record, AgentRunJournal.read(file))
        assertEquals("completed", run.record.state)
    }
    @Test fun aLineCutShortEndsTheRecordBeforeIt() = fixture { dir ->
        val run = AgentRunJournal(dir, "chat-a", false)
        run.beginTool("a", "shell_execute", """{"command":"one"}""")
        run.completeTool("a", "first", true)
        run.beginTool("b", "shell_execute", """{"command":"two"}""")
        val file = dir.listFiles()!!.single()
        file.appendText("""{"done":{"toolId":"b","name":"shell_exec""")
        val resumed = AgentRunJournal(dir, "chat-a", true)
        assertEquals(1, resumed.completedSteps)
        assertEquals("first", resumed.beginTool("x", "shell_execute", """{"command":"one"}""")?.output)
        assertThrows(IllegalStateException::class.java) { resumed.beginTool("y", "shell_execute", """{"command":"two"}""") }
    }
    @Test fun aRecordFromAnEarlierVersionIsReadAndItsRunFilesAreRemoved() = fixture { dir ->
        val old = AgentRunJournal(dir, "chat-a", false)
        old.beginTool("t", "shell_execute", """{"command":"ls"}""")
        old.completeTool("t", "a.txt", true)
        old.finish("interrupted", "So far")
        java.io.File(dir, "run-${old.id}.json").writeText("{}")
        val resumed = AgentRunJournal(dir, "chat-a", true)
        assertEquals(old.id, resumed.id)
        assertEquals("a.txt", resumed.beginTool("n", "shell_execute", """{"command":"ls"}""")?.output)
        assertEquals(listOf(dir.listFiles()!!.single().name), dir.list()!!.filter { it.startsWith("session-") })
    }
}
