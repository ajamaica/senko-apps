package com.usesenko.app.ui.settings.backup

/**
 * Who deletes a loaded package's folder: the page when it closes, unless a restore is still reading it, in which
 * case the restore does when it ends.
 */
internal class RestoreFolderLease {
    private var running = false
    private var closed = false

    @Synchronized fun begin() { running = true }

    /** The restore ended: true when the page has closed meanwhile, so the folder is to be deleted now. */
    @Synchronized fun end(): Boolean { running = false; return closed }

    /** The page is closing: true when no restore is reading the folder, so it may be deleted now. */
    @Synchronized fun close(): Boolean { closed = true; return !running }
}
