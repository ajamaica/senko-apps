package com.usesenko.app.office.core

import java.io.File

/** Runs autosave work later; injected so tests control time. */
fun interface DocAutosaveScheduler {
    fun schedule(delayMs: Long, work: () -> Unit): DocScheduledWork
}

fun interface DocScheduledWork {
    fun cancel()
}

/**
 * One open document (design spec §9): WordCraft (the Docs editor's session) edits it and hands over the `.docx`
 * bytes after each change ([externalEdit]); this writes them whole and moves them into place 1.5 s after the last
 * edit, on Done, on backgrounding and before a rename, and notices when the file changes on disk. A conflict stays
 * until [keepMine] or [takeTheirs]. Not thread safe; use it from the main thread. iOS mirror: DocumentSession.swift.
 */
class DocumentSession(
    target: File,
    private val scheduler: DocAutosaveScheduler,
    /** How the bytes replace the file: never through a link ([DocumentStore.overwrite]). */
    private val replace: (File, ByteArray) -> Unit = DocumentStore::overwriteInPlace,
) {
    sealed interface SaveState {
        data object Saved : SaveState
        data object Dirty : SaveState

        /** The file changed on disk since we last read or wrote it, so a save was refused; call [keepMine] or [takeTheirs]. */
        data object Conflict : SaveState
        data class Failed(val message: String) : SaveState
    }

    enum class ExternalChange {
        /** The file is as we last read or wrote it. */
        NONE,
        /** It changed on disk and we had no unsaved edits: the editor opens it again. */
        RELOADED,
        /** It changed on disk while we had unsaved edits; call [keepMine] or [takeTheirs]. */
        CONFLICT,
    }

    var target: File = target
        private set
    var state: SaveState = SaveState.Saved
        private set
    private var pending: DocScheduledWork? = null
    private var knownModified: Long = target.lastModified()
    /** The latest bytes WordCraft saved, written by the next save. */
    private var externalBytes: ByteArray? = null

    /**
     * Ask Senko holds the document (OfficeEditorModel.holdForAsk): WordCraft's saves are kept for the next save, but no
     * autosave is scheduled; the hold's end saves once.
     */
    var holdsAutosave = false
        set(value) {
            field = value
            if (value) holdAutosave()
        }

    /** The file changed on disk since we last read or wrote it (another app wrote it). Changes nothing. */
    val fileChangedOutside: Boolean get() = target.lastModified() != knownModified

    /**
     * Someone acting for the editor is about to write the file (the agent's edit on WordCraft's session): no autosave
     * may race that write into a false conflict (D2 review I-2).
     */
    fun holdAutosave() {
        pending?.cancel()
        pending = null
    }

    /** WordCraft couldn't save the edited document; the title row shows it and Done waits (D2 review I-1). */
    fun externalSaveFailed() {
        pending?.cancel()
        pending = null
        state = SaveState.Failed(SAVE_FAILED_MESSAGE)
    }

    /**
     * WordCraft saved the edited document: write these bytes with the next save, with the conflict check. During a
     * conflict the edit is kept but nothing is scheduled: the conflict stays until [keepMine] or [takeTheirs].
     */
    fun externalEdit(bytes: ByteArray) {
        externalBytes = bytes
        if (state == SaveState.Conflict) return
        state = SaveState.Dirty
        pending?.cancel()
        pending = null
        if (holdsAutosave) return
        pending = scheduler.schedule(AUTOSAVE_DELAY_MS) { save() }
    }

    /**
     * The file was just written with the document's current state by someone acting for the editor (the agent tool on
     * the editor's session): take it as saved, so the next save isn't a conflict.
     */
    fun adoptWrittenFile() {
        externalBytes = null
        pending?.cancel()
        pending = null
        knownModified = target.lastModified()
        if (state != SaveState.Conflict) state = SaveState.Saved
    }

    /**
     * Saves now if there is anything to save (call on Done and when the app
     * goes to the background). A failed save keeps the edits for the next
     * attempt. If the file changed on disk since we last read or wrote it,
     * nothing is written and the state becomes [SaveState.Conflict].
     */
    fun save(): Boolean = write(overwritingExternalChanges = false)

    private fun write(overwritingExternalChanges: Boolean): Boolean {
        pending?.cancel()
        pending = null
        if (state == SaveState.Saved) return true
        if (!overwritingExternalChanges && target.lastModified() != knownModified) {
            state = SaveState.Conflict
            return false
        }
        val bytes = externalBytes ?: run {
            state = SaveState.Saved
            return true
        }
        return try {
            // Written whole to a new hidden file, then moved into place (a link is replaced, never written through), with
            // the document's stable id put back on it (DocsDocumentId).
            OfficeDocumentId.docs.keeping(target) { replace(target, bytes) }
            knownModified = target.lastModified()
            state = SaveState.Saved
            true
        } catch (e: Exception) {
            state = SaveState.Failed(SAVE_FAILED_MESSAGE)
            false
        }
    }

    /** The editor opens a reloaded file again itself (WordCraft); this only tells it apart. */
    fun checkForExternalChange(): ExternalChange {
        val current = target.lastModified()
        if (current == knownModified) return ExternalChange.NONE
        if (state == SaveState.Saved) {
            knownModified = current
            return ExternalChange.RELOADED
        }
        pending?.cancel()
        pending = null
        state = SaveState.Conflict
        return ExternalChange.CONFLICT
    }

    /** The file was renamed (by us): keep editing it at its new place. */
    fun relocate(to: File) {
        target = to
        knownModified = to.lastModified()
    }

    /** Saves before the editor goes away. False when something is left unsaved (a conflict or a failed write). */
    fun close(): Boolean = if (state == SaveState.Conflict) false else save()

    /** After a conflict: overwrite the file with our edits. */
    fun keepMine(): Boolean {
        state = SaveState.Dirty
        return write(overwritingExternalChanges = true)
    }

    /** After a conflict: drop our edits and take the file's version (the editor opens it again). */
    fun takeTheirs() {
        pending?.cancel()
        pending = null
        externalBytes = null
        knownModified = target.lastModified()
        state = SaveState.Saved
    }

    /** The document is being deleted: drop pending edits so no autosave recreates the file. */
    fun discard() {
        pending?.cancel()
        pending = null
        externalBytes = null
        state = SaveState.Saved
    }

    companion object {
        const val AUTOSAVE_DELAY_MS = 1_500L

        /** Shown for any failed save; exception messages can carry a file path. */
        const val SAVE_FAILED_MESSAGE = "Couldn't save the document."
    }
}
