package com.usesenko.app.ui.voice

import java.io.File
import java.util.UUID
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class VoiceMeetingFilesTest {
    @get:Rule val temp = TemporaryFolder()
    private fun store() = VoiceMeetingFiles(File(temp.root, "draft/current.json"), File(temp.root, "shared/Voice"))
    private fun draft(title: String = "Planning") = VoiceMeetingDraft(UUID.randomUUID().toString(), title,
        "Ana: mañana a las 10.\n李: 同意。 🎙️\nNo owner was assigned.", "## Decisions\nMeet tomorrow.\n## Action items\nOwner not specified.")

    @Test fun recentNotesKeepTheDraftAndUnrelatedFilesIntact() {
        val files = store()
        val active = draft("Unfinished")
        files.writeDraft(active)
        val previous = draft()
        val archive = files.archive(previous, "Meeting")
        File(archive.parentFile, "other.md").writeText("unrelated")
        File(archive.parentFile, "meeting-bad.md").writeText("# Not a note")
        val entry = files.entries().single()
        assertEquals(previous.title, entry.title)
        assertEquals(previous, entry.read())
        assertEquals(active, files.readDraft())
    }

    @Test fun reopeningRestoresTranscriptAndNotesWithoutLosingUnicode() {
        val meeting = draft()
        store().writeDraft(meeting)
        assertEquals(meeting, store().readDraft())
    }
    @Test fun exportIncludesCompleteTranscriptAndNotes() {
        val meeting = draft()
        val file = store().archive(meeting, "Meeting")
        assertTrue(file.readText().contains(meeting.transcript))
        assertTrue(file.readText().contains(meeting.notes))
        assertEquals(1, file.parentFile!!.listFiles()!!.size)
    }
    @Test fun newMeetingDoesNotOverwritePreviousArchive() {
        val first = draft()
        val originalFile = store().archive(first, "Meeting")
        val second = draft().copy(transcript = "A different conversation")
        val secondFile = store().archive(second, "Meeting")
        store().writeDraft(second)
        assertNotEquals(originalFile, secondFile)
        assertTrue(originalFile.readText().contains(first.transcript))
        assertEquals(second, store().readDraft())
    }
    @Test fun titleCannotEscapeArchiveDirectory() {
        val meeting = draft("../../outside/notes")
        val file = store().archive(meeting, "Meeting")
        assertEquals(File(temp.root, "shared/Voice").canonicalFile, file.parentFile!!.canonicalFile)
        assertFalse(File(temp.root, "outside").exists())
    }
    @Test fun invalidDraftIdCannotEscapeArchiveDirectory() {
        assertThrows(IllegalArgumentException::class.java) { store().archive(draft().copy(id = "../../escape"), "Meeting") }
    }
    @Test fun regeneratingNotesUpdatesSameFileAndRetainsTranscript() {
        val meeting = draft()
        val file = store().archive(meeting, "Meeting")
        val revised = meeting.copy(notes = "Updated notes")
        assertEquals(file, store().archive(revised, "Meeting"))
        assertTrue(file.readText().contains(meeting.transcript))
        assertTrue(file.readText().contains("Updated notes"))
        assertFalse(file.readText().contains(meeting.notes))
    }
    @Test fun editingAnArchivedMeetingRefreshesItsSharedDocument() {
        val files = store()
        val meeting = draft()
        val exported = files.archive(meeting, "Meeting")
        val edited = meeting.copy(title = "Corrected title", transcript = "Corrected transcript", notes = "Corrected notes")
        files.writeDraft(edited)
        assertEquals(edited, files.readDraft())
        assertTrue(exported.readText().contains(edited.title))
        assertTrue(exported.readText().contains(edited.transcript))
        assertTrue(exported.readText().contains(edited.notes))
        assertFalse(exported.readText().contains(meeting.transcript))
    }

    @Test fun deleteArchiveRemovesOnlyValidNoteFiles() {
        val files = store()
        val first = files.archive(draft("First"), "Meeting")
        val second = files.archive(draft("Second"), "Meeting")
        val unrelated = File(first.parentFile, "other.md").apply { writeText("# Keep") }
        val outside = File(temp.root, "meeting-${UUID.randomUUID()}.md").apply { writeText("# Outside") }

        assertTrue(files.deleteArchive(first))
        assertFalse(first.exists())
        assertTrue(second.exists())
        assertEquals(listOf("Second"), files.entries().map { it.title })
        assertFalse(files.deleteArchive(first))
        assertFalse(files.deleteArchive(unrelated))
        assertFalse(files.deleteArchive(outside))
        assertTrue(unrelated.exists())
        assertTrue(outside.exists())
    }

    @Test fun clearDraftRemovesDraftWithoutTouchingArchives() {
        val files = store()
        val saved = files.archive(draft("Saved"), "Meeting")
        files.writeDraft(draft("In progress"))
        assertNotNull(files.readDraft())

        files.clearDraft()
        assertNull(files.readDraft())
        assertTrue(saved.exists())
    }
}
