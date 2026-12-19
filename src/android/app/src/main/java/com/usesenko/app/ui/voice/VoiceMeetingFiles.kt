package com.usesenko.app.ui.voice

import java.io.File
import java.nio.file.AtomicMoveNotSupportedException
import java.nio.file.Files
import java.nio.file.StandardCopyOption.ATOMIC_MOVE
import java.nio.file.StandardCopyOption.REPLACE_EXISTING
import java.util.UUID
import org.json.JSONObject

internal data class VoiceMeetingDraft(val id: String, val title: String, val transcript: String, val notes: String)

internal data class VoiceArchiveEntry(val file: File, val title: String, val preview: String, val modified: Long) {
    fun read(): VoiceMeetingDraft {
        val text = file.readText().replace("\r\n", "\n")
        val body = text.substringAfter('\n', text)
        val separator = "\n## Transcript\n"
        return VoiceMeetingDraft(file.nameWithoutExtension.removePrefix("meeting-"), title,
            body.substringAfter(separator, body).trim(), body.substringBefore(separator, "").trim())
    }
}

/** User titles are document content, never paths. Drafts and exports replace atomically. */
internal class VoiceMeetingFiles(private val draftFile: File, private val archiveDirectory: File) {
    /** Load just the beginning of the existing Markdown documents for the list. */
    fun entries(): List<VoiceArchiveEntry> = archiveDirectory.listFiles().orEmpty().mapNotNull { file ->
        if (!file.name.startsWith("meeting-") || file.extension != "md" || !file.isFile ||
            Files.isSymbolicLink(file.toPath())) return@mapNotNull null
        val id = file.nameWithoutExtension.removePrefix("meeting-")
        if (runCatching { UUID.fromString(id).toString() }.getOrNull() != id.lowercase()) return@mapNotNull null
        val prefix = runCatching {
            file.bufferedReader().use { reader ->
                val chars = CharArray(600)
                String(chars, 0, reader.read(chars).coerceAtLeast(0))
            }
        }.getOrNull() ?: return@mapNotNull null
        val title = prefix.lineSequence().first().removePrefix("# ").trim()
        val preview = prefix.lineSequence().drop(1).map(String::trim)
            .firstOrNull { it.isNotEmpty() && !it.startsWith("#") }.orEmpty()
        VoiceArchiveEntry(file, title, preview, file.lastModified())
    }.sortedByDescending { it.modified }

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

    /** Deletes a saved Voice note file only when it lives in [archiveDirectory] and matches `meeting-<UUID>.md`. */
    fun deleteArchive(file: File): Boolean {
        val path = file.toPath()
        if (!Files.exists(path) || Files.isSymbolicLink(path) || !file.isFile) return false
        val parent = runCatching { file.parentFile?.canonicalFile }.getOrNull() ?: return false
        val expectedParent = runCatching { archiveDirectory.canonicalFile }.getOrNull() ?: return false
        if (parent != expectedParent) return false
        if (!file.name.startsWith("meeting-") || file.extension != "md") return false
        val id = file.nameWithoutExtension.removePrefix("meeting-")
        if (runCatching { UUID.fromString(id).toString() }.getOrNull() != id.lowercase()) return false
        return Files.deleteIfExists(path)
    }

    fun clearDraft() {
        Files.deleteIfExists(draftFile.toPath())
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
