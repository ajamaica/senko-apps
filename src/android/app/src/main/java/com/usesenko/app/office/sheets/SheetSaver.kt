package com.usesenko.app.office.sheets

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

/**
 * Saves a spreadsheet [delayMs] after its last committed edit, and at once on [flush] (going to the
 * background, closing). [save] gets the revision to write and reports whether it was written; a failed
 * save leaves the edit unsaved, so the next change or flush tries again. Saves never overlap.
 * No Android types (JVM tests with virtual time).
 */
class SheetSaver(
    private val scope: CoroutineScope,
    private val delayMs: Long = DEFAULT_DELAY_MS,
    /** Told after each step here whether an edit waits for its save. */
    private val onDirty: (Boolean) -> Unit = {},
    private val save: suspend (revision: Long) -> Boolean,
) {
    private val lane = Mutex()
    private var pending: Job? = null

    /** The newest revision a committed edit produced. */
    @Volatile var latest = 0L
        private set

    /** The newest revision written to the file. */
    @Volatile var saved = 0L
        private set

    val dirty: Boolean get() = latest > saved

    /** Marks [revision] as the file's state to save once the debounce ends (an older one is ignored). */
    fun opened(revision: Long) {
        latest = revision
        saved = revision
        onDirty(false)
    }

    /** A committed edit (or undo, redo) reached [revision]: save it after [delayMs] without another edit. */
    fun changed(revision: Long) {
        if (revision > latest) latest = revision
        onDirty(dirty)
        pending?.cancel()
        pending = scope.launch {
            delay(delayMs)
            // Only the wait is cancelled by a newer edit; a save that started always finishes.
            withContext(NonCancellable) { write() }
        }
    }

    /** Saves now when anything is unsaved, after a save already in progress. */
    suspend fun flush() {
        pending?.cancel()
        pending = null
        write()
    }

    private suspend fun write() {
        lane.withLock {
            val target = latest
            if (target <= saved) return
            if (save(target)) saved = maxOf(saved, target)
            onDirty(dirty)
        }
    }

    companion object {
        const val DEFAULT_DELAY_MS = 1_000L
    }
}
