package com.usesenko.app.office.editor

import java.io.File

/**
 * Removes old share exports (OfficeExport's `share/office-export/<UUID>/`
 * folders) and old camera captures (plain files in `share/office-camera/`,
 * left behind when the process died with the camera out). Nothing else
 * deletes them, so entries older than [MAX_AGE_MS] are swept: the editor
 * sweeps both folders when it opens, and the Documents screen sweeps the
 * export folders on resume (a stale capture waits for the next editor open).
 * Newer ones stay: a share target
 * may still be reading them, or the camera may still be writing. Blocking:
 * call off the main thread.
 */
object OfficeExportCleanup {
    const val MAX_AGE_MS = 60 * 60 * 1000L

    /** Whether a folder last modified at [modifiedMs] is old enough to delete at [nowMs]. */
    fun isStale(modifiedMs: Long, nowMs: Long, maxAgeMs: Long = MAX_AGE_MS): Boolean =
        modifiedMs > 0 && nowMs - modifiedMs > maxAgeMs

    /**
     * Deletes [root]'s stale folders (with their contents), and its stale plain
     * files too when [files] (the camera's captures); returns how many went.
     */
    fun sweep(root: File, nowMs: Long = System.currentTimeMillis(), files: Boolean = false): Int {
        val entries = root.listFiles { entry -> entry.isDirectory || (files && entry.isFile) }.orEmpty()
        var removed = 0
        for (entry in entries) {
            if (isStale(entry.lastModified(), nowMs) && entry.deleteRecursively()) removed++
        }
        return removed
    }
}
