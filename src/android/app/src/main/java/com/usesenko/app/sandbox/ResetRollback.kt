package com.usesenko.app.sandbox

import java.io.File

/**
 * What a reset does when it fails part way, written apart from the guest runtime so the order
 * and the cases can be tested without one. [R] is the runtime.
 */
internal class ResetRollback<R : Any>(
    private val cancel: (R) -> Unit,
    private val resume: (R) -> Unit,
    /** Make the previous runtime's folder the one the next start uses. Throws when it cannot. */
    private val restorePointer: (R) -> Unit,
    /** The previous runtime is the current one again, booted or not as it was. */
    private val makeCurrent: (R) -> Unit,
    /** The new runtime stays the current one and is marked booted. */
    private val keepCurrent: (R) -> Unit,
    /** Stop the shells that were started while the new runtime was current. */
    private val retireSessions: () -> Unit,
    /** Delete what this attempt made: the new generation's folder, its backup, the fresh-install flag. */
    private val discardAttempt: () -> Unit,
) {
    /**
     * [candidateIsCurrent]: the new runtime had been made the current one. [pointerMoved]: the
     * on-disk pointer had been, or was being, rewritten to name it. A failure to put the pointer
     * back is attached to [failure] as suppressed.
     */
    fun undo(candidate: R?, previous: R?, candidateIsCurrent: Boolean, pointerMoved: Boolean, failure: Throwable) {
        if (candidateIsCurrent && previous == null) {
            // There was no runtime to go back to. The new one stays, and stays usable.
            resume(candidate!!)
            keepCurrent(candidate)
            return
        }
        // The pointer first: what happens to the new runtime depends on what the disk says.
        var diskNamesPrevious = !pointerMoved
        if (pointerMoved && previous != null) {
            try {
                restorePointer(previous)
                diskNamesPrevious = true
            } catch (pointer: Throwable) {
                failure.addSuppressed(pointer)
                if (candidateIsCurrent) {
                    // The next start will use the new runtime, so this process does too: memory
                    // and disk agree, the new runtime is not cancelled and nothing is deleted.
                    resume(candidate!!)
                    keepCurrent(candidate)
                    return
                }
            }
        }
        // A cancelled runtime is never left as the current one.
        retireSessions()
        candidate?.let(cancel)
        if (candidateIsCurrent && previous != null) makeCurrent(previous)
        previous?.let(resume)
        // Only when the disk is known to name the previous runtime is the new folder deleted.
        if (diskNamesPrevious) discardAttempt()
    }
}

/**
 * Make [directory] the runtime the next start uses: a generation through [activate], the
 * pre-generation store at [base] by having no pointer file at all.
 */
internal fun selectRuntimeDirectory(base: File, directory: File, activate: (File) -> Unit) {
    if (directory != base) return activate(directory)
    // The pointer, the copy an older write left beside it, and an unfinished new one.
    for (name in listOf("current", "current.bak", "current.new")) {
        val file = File(base, name)
        if (!file.delete() && file.exists()) throw java.io.IOException("Could not remove the runtime pointer")
    }
}
