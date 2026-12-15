package com.usesenko.app.ui.voice

import java.io.File
import java.nio.file.AtomicMoveNotSupportedException
import java.nio.file.Files
import java.nio.file.StandardCopyOption.ATOMIC_MOVE
import java.nio.file.StandardCopyOption.REPLACE_EXISTING
import java.util.UUID
import org.json.JSONObject

internal data class VoiceMeetingDraft(val id: String, val title: String, val transcript: String, val notes: String)

/** User titles are document content, never paths. Drafts and exports replace atomically. */
internal class VoiceMeetingFiles(private val draftFile: File, private val archiveDirectory: File) {
    fun readDraft(): VoiceMeetingDraft? {
        if (!draftFile.exists()) return null
        val json = JSONObject(draftFile.readText())
        return VoiceMeetingDraft(json.getString("id"), json.getString("title"), json.getString("transcript"), json.getString("notes"))
    }
    fun writeDraft(draft: VoiceMeetingDraft, fallbackTitle: String = "Meeting") {
        writeAtomic(draftFile, JSONObject().put("id", draft.id).put("title", draft.title)
            .put("transcript", draft.transcript).put("notes", draft.notes).toString())
        // Once exported, edits update the same shared document too.
        if (archiveFile(draft.id).exists()) archive(draft, fallbackTitle)
    }
    fun archiveFile(id: String): File {
        val validId = UUID.fromString(id).toString()
        return File(archiveDirectory, "meeting-$validId.md")
    }
    fun archive(draft: VoiceMeetingDraft, fallbackTitle: String): File {
        val file = archiveFile(draft.id)
        writeAtomic(file, markdown(draft, fallbackTitle))
        return file
    }
    fun markdown(draft: VoiceMeetingDraft, fallbackTitle: String): String =
        "# ${draft.title.ifBlank { fallbackTitle }}\n\n${draft.notes}\n\n## Transcript\n\n${draft.transcript}\n"
    private fun writeAtomic(file: File, text: String) {
        Files.createDirectories(file.parentFile!!.toPath())
        val temporary = Files.createTempFile(file.parentFile!!.toPath(), ".voice-", ".tmp")
        try {
            Files.write(temporary, text.toByteArray(Charsets.UTF_8))
            try { Files.move(temporary, file.toPath(), ATOMIC_MOVE, REPLACE_EXISTING) }
            catch (_: AtomicMoveNotSupportedException) { Files.move(temporary, file.toPath(), REPLACE_EXISTING) }
        } finally { Files.deleteIfExists(temporary) }
    }
}
