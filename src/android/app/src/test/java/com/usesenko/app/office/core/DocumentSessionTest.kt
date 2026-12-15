package com.usesenko.app.office.core

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assume
import org.junit.Test
import java.io.File

/**
 * The session that writes WordCraft's `.docx` bytes: autosave, conflicts, renames, failures. iOS mirror:
 * DocumentSessionTests.swift.
 */
class DocumentSessionTest {
    private class ManualScheduler : DocAutosaveScheduler {
        val delays = mutableListOf<Long>()
        private val works = mutableListOf<Pair<() -> Unit, BooleanArray>>()

        override fun schedule(delayMs: Long, work: () -> Unit): DocScheduledWork {
            delays += delayMs
            val cancelled = booleanArrayOf(false)
            works += work to cancelled
            return DocScheduledWork { cancelled[0] = true }
        }

        val pendingCount get() = works.count { !it.second[0] }

        fun runPending() {
            works.filter { !it.second[0] }.forEach { (work, cancelled) ->
                cancelled[0] = true
                work()
            }
        }
    }

    private fun copyOfFixture(): File {
        val file = File(OfficeFixtures.temporaryDirectory(), "doc.docx")
        OfficeFixtures.fixture("01-plain.docx").copyTo(file)
        return file
    }

    /** The bytes WordCraft hands over after an edit (any bytes do: the session writes them as they are). */
    private fun bytes(text: String) = "docx:$text".toByteArray()

    /** Writes [data] and moves the file's modification time on, as another app's save would. */
    private fun touch(file: File, data: ByteArray) {
        file.writeBytes(data)
        file.setLastModified(System.currentTimeMillis() + 60_000)
    }

    @Test fun editsAutosaveOnceAfterTheLastChange() {
        val file = copyOfFixture()
        val scheduler = ManualScheduler()
        val session = DocumentSession(file, scheduler)
        session.externalEdit(bytes("one"))
        session.externalEdit(bytes("two"))
        assertEquals(DocumentSession.SaveState.Dirty, session.state)
        assertEquals(listOf(DocumentSession.AUTOSAVE_DELAY_MS, DocumentSession.AUTOSAVE_DELAY_MS), scheduler.delays)
        assertEquals("a later edit replaces the pending autosave", 1, scheduler.pendingCount)
        scheduler.runPending()
        assertEquals(DocumentSession.SaveState.Saved, session.state)
        assertArrayEquals(bytes("two"), file.readBytes())
    }

    @Test fun saveNowCancelsThePendingAutosave() {
        val file = copyOfFixture()
        val scheduler = ManualScheduler()
        val session = DocumentSession(file, scheduler)
        session.externalEdit(bytes("x"))
        assertTrue(session.save())
        assertEquals(0, scheduler.pendingCount)
        assertArrayEquals(bytes("x"), file.readBytes())
    }

    @Test fun nothingToSaveLeavesTheFileAlone() {
        val file = copyOfFixture()
        val original = file.readBytes()
        val session = DocumentSession(file, ManualScheduler())
        assertTrue(session.close())
        assertArrayEquals(original, file.readBytes())
    }

    @Test fun failedSaveKeepsEditsAndRetries() {
        val folder = OfficeFixtures.temporaryDirectory()
        val file = File(folder, "doc.docx")
        OfficeFixtures.fixture("01-plain.docx").copyTo(file)
        val session = DocumentSession(file, ManualScheduler())
        session.externalEdit(bytes("kept"))
        // The folder is read-only: the atomic write fails (not as root, which writes anyway).
        Assume.assumeTrue(folder.setWritable(false))
        try {
            Assume.assumeFalse("running as root", runCatching { File(folder, "probe").createNewFile() }.getOrDefault(false))
            assertFalse(session.save())
            assertTrue(session.state.toString(), session.state is DocumentSession.SaveState.Failed)
        } finally {
            folder.setWritable(true)
        }
        assertTrue("the edit is kept for the next attempt", session.save())
        assertArrayEquals(bytes("kept"), file.readBytes())
    }

    @Test fun wordCraftsFailedSaveShowsUntilTheNextEdit() {
        val file = copyOfFixture()
        val scheduler = ManualScheduler()
        val session = DocumentSession(file, scheduler)
        session.externalEdit(bytes("one"))
        session.externalSaveFailed()
        assertEquals(DocumentSession.SaveState.Failed(DocumentSession.SAVE_FAILED_MESSAGE), session.state)
        assertEquals("no autosave writes the last good bytes as if they were current", 0, scheduler.pendingCount)
        session.externalEdit(bytes("two"))
        assertEquals(DocumentSession.SaveState.Dirty, session.state)
    }

    @Test fun externalChangeReloadsWhenThereAreNoLocalEdits() {
        val file = copyOfFixture()
        val session = DocumentSession(file, ManualScheduler())
        touch(file, bytes("theirs"))
        assertEquals(DocumentSession.ExternalChange.RELOADED, session.checkForExternalChange())
        assertEquals(DocumentSession.SaveState.Saved, session.state)
        assertEquals("the reloaded file is the known one", DocumentSession.ExternalChange.NONE, session.checkForExternalChange())
    }

    @Test fun externalChangeWithLocalEditsIsAConflict() {
        val file = copyOfFixture()
        val scheduler = ManualScheduler()
        val session = DocumentSession(file, scheduler)
        session.externalEdit(bytes("mine"))
        touch(file, bytes("theirs"))
        assertEquals(DocumentSession.ExternalChange.CONFLICT, session.checkForExternalChange())
        assertEquals(DocumentSession.SaveState.Conflict, session.state)
        assertEquals(0, scheduler.pendingCount)
        assertTrue(session.keepMine())
        assertArrayEquals(bytes("mine"), file.readBytes())
        session.externalEdit(bytes("again"))
        assertTrue("after Keep Mine the file is ours again", session.save())
        assertArrayEquals(bytes("again"), file.readBytes())
    }

    @Test fun autosaveNeverOverwritesAnExternalChange() {
        val file = copyOfFixture()
        val scheduler = ManualScheduler()
        val session = DocumentSession(file, scheduler)
        session.externalEdit(bytes("mine"))
        touch(file, bytes("theirs"))
        scheduler.runPending()
        assertEquals(DocumentSession.SaveState.Conflict, session.state)
        assertArrayEquals(bytes("theirs"), file.readBytes())
        assertFalse("Done waits for the user's choice", session.close())
        assertTrue(session.keepMine())
        assertArrayEquals(bytes("mine"), file.readBytes())
    }

    @Test fun deletedFileIsAConflictAndKeepMineRestoresIt() {
        val file = copyOfFixture()
        val session = DocumentSession(file, ManualScheduler())
        session.externalEdit(bytes("mine"))
        file.delete()
        assertFalse(session.save())
        assertEquals(DocumentSession.SaveState.Conflict, session.state)
        assertTrue(session.keepMine())
        assertArrayEquals(bytes("mine"), file.readBytes())
    }

    @Test fun aConflictStaysUntilTheUserChoosesAndTakeTheirsDropsTheEdits() {
        val file = copyOfFixture()
        val scheduler = ManualScheduler()
        val session = DocumentSession(file, scheduler)
        session.externalEdit(bytes("mine"))
        touch(file, bytes("theirs"))
        assertEquals(DocumentSession.ExternalChange.CONFLICT, session.checkForExternalChange())
        session.externalEdit(bytes("more"))
        assertEquals("an edit during a conflict keeps the conflict", DocumentSession.SaveState.Conflict, session.state)
        assertEquals(0, scheduler.pendingCount)
        session.takeTheirs()
        assertEquals(DocumentSession.SaveState.Saved, session.state)
        assertTrue(session.close())
        assertArrayEquals("Use the File's Version writes nothing", bytes("theirs"), file.readBytes())
    }

    @Test fun relocateFollowsARename() {
        val file = copyOfFixture()
        val session = DocumentSession(file, ManualScheduler())
        val renamed = File(file.parentFile, "renamed.docx")
        assertTrue(file.renameTo(renamed))
        session.relocate(renamed)
        session.externalEdit(bytes("after rename"))
        assertTrue(session.save())
        assertArrayEquals(bytes("after rename"), renamed.readBytes())
        assertFalse(file.exists())
    }

    @Test fun aWrittenFileIsTakenAsSaved() {
        val file = copyOfFixture()
        val scheduler = ManualScheduler()
        val session = DocumentSession(file, scheduler)
        session.externalEdit(bytes("typing"))
        session.holdAutosave()
        assertEquals("no autosave races the agent's write", 0, scheduler.pendingCount)
        // The agent's edit on the editor's session wrote the file.
        touch(file, bytes("agent"))
        session.adoptWrittenFile()
        assertEquals(DocumentSession.SaveState.Saved, session.state)
        assertEquals("the session's own write is no outside change", DocumentSession.ExternalChange.NONE, session.checkForExternalChange())
        assertTrue(session.close())
        assertArrayEquals(bytes("agent"), file.readBytes())
    }

    @Test fun discardDropsPendingEditsSoNothingIsWritten() {
        val file = copyOfFixture()
        val scheduler = ManualScheduler()
        val session = DocumentSession(file, scheduler)
        session.externalEdit(bytes("gone"))
        file.delete()
        session.discard()
        scheduler.runPending()
        assertTrue(session.close())
        assertFalse(file.exists())
    }
}
