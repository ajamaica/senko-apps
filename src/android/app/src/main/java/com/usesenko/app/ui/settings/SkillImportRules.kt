package com.usesenko.app.ui.settings

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.usesenko.app.data.repository.SkillArchiveReader
import com.usesenko.app.data.repository.SkillDownloadHttp
import com.usesenko.app.data.repository.SkillImportDeclined
import com.usesenko.app.data.repository.SkillNameReserved
import com.usesenko.app.data.repository.SkillRepository
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** The most a skill may weigh, however it arrives: a picked file, a download, pasted text. 20 MiB. */
internal const val MAX_SKILL_BYTES = SkillArchiveReader.ARCHIVE_LIMIT

/** The same limit as the whole megabytes a message names. */
internal const val MAX_SKILL_MEGABYTES = MAX_SKILL_BYTES / (1024 * 1024)

/** The most a skill's document may weigh when it is pasted, as when it is downloaded: 1 MiB. */
internal const val MAX_SKILL_DOCUMENT_BYTES = SkillDownloadHttp.DOCUMENT_LIMIT

/** A limit in the whole megabytes a message names, at least 1. */
internal fun megabytes(bytes: Int): Int = maxOf(1, bytes / (1024 * 1024))

/**
 * Whether [text] would take more than [limit] bytes as the UTF-8 file a skill is stored as. Counted without building
 * that file: a pasted text can be many megabytes.
 */
internal fun skillTextTooLarge(text: String, limit: Int = MAX_SKILL_BYTES): Boolean {
    // Every character is at least one byte and at most three (a surrogate pair is four for its two).
    if (text.length > limit) return true
    if (text.length.toLong() * 3 <= limit) return false
    var bytes = 0L
    var index = 0
    while (index < text.length) {
        val character = text[index]
        when {
            character.code < 0x80 -> bytes += 1
            character.code < 0x800 -> bytes += 2
            character.isHighSurrogate() && index + 1 < text.length && text[index + 1].isLowSurrogate() -> { bytes += 4; index++ }
            // A lone surrogate cannot be encoded and is written as one replacement byte.
            character.isSurrogate() -> bytes += 1
            else -> bytes += 3
        }
        if (bytes > limit) return true
        index++
    }
    return false
}

/** The document a paste imports: the pasted text without the white space around it. */
internal fun pastedSkillDocument(pasted: String): String = pasted.trim()

/** What the import sheet asks of the skills repository. A test puts stand-ins here. */
internal class SkillImportActions(
    /**
     * Fetches and imports the skill at an address, on threads of its own; null when the address or its document cannot
     * be used. When the document would replace one of the user's skills it asks the given question first.
     */
    val fromUrl: suspend (String, suspend (String) -> Boolean) -> SkillRepository.Skill?,
    /** Imports pasted text; null when it is not a skill. It blocks, so the sheet calls it off the main thread. */
    val fromText: (String) -> SkillRepository.Skill?,
    /** The most pasted text may weigh, in the bytes it is stored as. */
    val maxBytes: Int = MAX_SKILL_DOCUMENT_BYTES,
    /** The name of the user's own skill that importing a document would replace, or null. */
    val replaces: (String) -> String? = { null },
) {
    companion object {
        fun of(repository: SkillRepository) = SkillImportActions({ url, mayReplace -> repository.importFromGitHub(url, mayReplace) }, { text ->
            // Refused with its own message, not as text that is no skill.
            if (repository.isReservedSkillDocument(text)) throw SkillNameReserved()
            repository.importFromContent(text)
        }, replaces = repository::userSkillReplacedBy)
    }
}

/** What importing a picked file asks of the skills repository. A test puts stand-ins here. */
internal class SkillFileImport(
    /** The skill document inside an archive, read without importing anything; null when there is none. */
    val archiveDocument: suspend (ByteArray) -> String?,
    /** Whether a document names a bundled or managed skill. */
    val isReserved: (String) -> Boolean,
    /** The name of the user's own skill that importing a document would replace, or null. */
    val replaces: (String) -> String?,
    /** Imports an archive; the flag says whether it may replace one of the user's skills. True when imported. */
    val importArchive: (ByteArray, Boolean) -> Boolean,
    /** Imports a single document; the flag says whether it may replace one of the user's skills. True when imported. */
    val importDocument: (String, Boolean) -> Boolean,
) {
    companion object {
        fun of(repository: SkillRepository) = SkillFileImport(
            // Decoding up to 20 MiB of archive is not work for the main thread.
            archiveDocument = { bytes -> withContext(Dispatchers.Default) { repository.archiveDocument(bytes) } },
            isReserved = repository::isReservedSkillDocument,
            replaces = repository::userSkillReplacedBy,
            importArchive = { bytes, replaceAllowed ->
                java.io.ByteArrayInputStream(bytes).use { repository.importFromArchive(it, replaceAllowed) != null }
            },
            importDocument = { text, replaceAllowed ->
                repository.importDocument(text, SkillRepository.ImportSource.FILE, replaceAllowed) != null
            },
        )

        /** Whether picked bytes start like a ZIP archive (local file, empty or spanned); providers often drop the extension. */
        fun isArchive(bytes: ByteArray): Boolean = bytes.size >= 4 &&
            bytes[0] == 0x50.toByte() && bytes[1] == 0x4B.toByte() &&
            (bytes[2] == 0x03.toByte() || bytes[2] == 0x05.toByte() || bytes[2] == 0x07.toByte())
    }

    /**
     * Imports picked [bytes], an archive or a document, and says whether it was imported. When its document would
     * replace one of the user's own skills, [mayReplace] is asked with that skill's name before anything is written,
     * and nothing holds the skills lock while it waits; a no throws [SkillImportDeclined]. A bundled or managed
     * skill's name throws [SkillNameReserved].
     */
    suspend fun import(bytes: ByteArray, mayReplace: suspend (String) -> Boolean): Boolean {
        val archive = isArchive(bytes)
        val document = if (archive) archiveDocument(bytes) else String(bytes, Charsets.UTF_8)
        if (document != null && isReserved(document)) throw SkillNameReserved()
        val replaced = document?.let(replaces)
        if (replaced != null && !mayReplace(replaced)) throw SkillImportDeclined()
        val imported = if (archive) importArchive(bytes, replaced != null) else importDocument(document.orEmpty(), replaced != null)
        // Refused without a yes because a skill of that name appeared meanwhile: say so, not "invalid".
        if (!imported && replaced == null) document?.let(replaces)?.let { throw SkillNameTakenMeanwhile(it) }
        return imported
    }
}

/** An import was refused because one of the user's skills, [name], appeared after the replace check. */
internal class SkillNameTakenMeanwhile(val name: String) : IllegalStateException("A skill of that name appeared during the import")

/**
 * The import sheet's question before an import replaces one of the user's own skills: [ask] shows it with the
 * skill's name and waits for [answer]. A sheet that closes while it waits ends the waiting import with it.
 */
internal class SkillReplaceQuestion {
    /** The name of the skill the open question is about; null while nothing is asked. */
    var asking by mutableStateOf<String?>(null)
        private set
    private var pending: CompletableDeferred<Boolean>? = null

    suspend fun ask(name: String): Boolean {
        val answer = CompletableDeferred<Boolean>()
        pending = answer
        asking = name
        try {
            return answer.await()
        } finally {
            if (pending === answer) {
                pending = null
                asking = null
            }
        }
    }

    fun answer(replace: Boolean) {
        pending?.complete(replace)
    }
}

/**
 * The import sheet's one import at a time, whichever tab started it, and the
 * message its last attempt left. While one runs every way to start another is
 * off; a start that still arrives is refused.
 */
internal class SkillImportRun {
    var running by mutableStateOf(false)
        private set

    /** What the last attempt has to say; null after a success and while an attempt runs. */
    var error by mutableStateOf<String?>(null)

    /**
     * Starts [work] in [scope] unless an import is running, and says whether it did. A new attempt clears the
     * previous message at once; what [work] returns becomes the message (null for a success). The run is free again
     * when [work] ends, also when it fails or is cancelled with [scope].
     */
    fun start(scope: CoroutineScope, work: suspend () -> String?): Boolean {
        if (running) return false
        running = true
        error = null
        scope.launch {
            try {
                error = work()
            } finally {
                running = false
            }
        }
        return true
    }
}
