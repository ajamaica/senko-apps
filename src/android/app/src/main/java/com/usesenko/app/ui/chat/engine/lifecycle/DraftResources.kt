package com.usesenko.app.ui.chat.engine.lifecycle

import java.io.File

/**
 * Moves what a draft chat left on disk to the folder of the session it
 * became: its session folder's attachments, offloads, workspace and browser
 * files, and its browser tab snapshot.
 */
internal object DraftResources {

    /** Session subfolders that follow a draft to its stored id. */
    val MOVED_FOLDERS = listOf("attachments", "offloads", "workspace", "browser")

    fun sessionFolder(filesDir: File, sessionId: String): File = File(File(filesDir, "senko-sessions"), sessionId)

    fun tabSnapshot(filesDir: File, sessionId: String): File = File(File(filesDir, "browser_tabs"), "$sessionId.json")

    /**
     * Moves the draft's session folder content. A child whose name already
     * exists in the target is not moved, and the whole draft folder is then
     * deleted, that child and any other subfolder included (spec E9, kept
     * on purpose). [onFailure] gets each child that could not be moved.
     * Returns false, having done nothing, when the draft has no session folder.
     */
    fun moveSessionFolder(filesDir: File, draftId: String, newId: String, onFailure: (File, Exception) -> Unit): Boolean {
        val draft = sessionFolder(filesDir, draftId)
        if (!draft.isDirectory) return false
        val target = sessionFolder(filesDir, newId).apply { mkdirs() }
        for (name in MOVED_FOLDERS) {
            val from = File(draft, name)
            if (!from.exists()) continue
            val into = File(target, name).apply { mkdirs() }
            for (child in from.listFiles().orEmpty()) {
                val destination = File(into, child.name)
                if (destination.exists()) continue
                try {
                    moveOne(child, destination)
                } catch (e: Exception) {
                    onFailure(child, e)
                }
            }
        }
        // Guest links in the draft's folders are removed, never followed.
        com.usesenko.app.sandbox.GuestFolderFiles.deleteTree(draft)
        return true
    }

    /**
     * Moves the draft's tab snapshot, unless the stored id already has one;
     * then both stay where they are.
     */
    fun moveTabSnapshot(filesDir: File, draftId: String, newId: String) {
        val from = tabSnapshot(filesDir, draftId)
        val to = tabSnapshot(filesDir, newId)
        if (!from.exists() || to.exists()) return
        moveOne(from, to)
    }

    /** Rename, or copy then delete when the rename does not take. */
    private fun moveOne(from: File, to: File) {
        if (from.renameTo(to)) return
        from.copyRecursively(to)
        com.usesenko.app.sandbox.GuestFolderFiles.deleteTree(from)
    }
}
