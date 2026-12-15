package com.usesenko.app.ui.preview

import com.usesenko.app.sandbox.GuestFolderFiles
import java.io.File
import java.io.InputStream
import java.util.UUID

/**
 * Private copies of preview files handed to an outside app ("Open in browser"). The outside app
 * reads its content URI later, by path, so granting the chat's own file would let a link swapped
 * in at that name after the check reach another file inside the provider's roots (another chat's).
 * The copy is made from the file the preview checked and opened, into its own folder under
 * `cache/shared/preview-share`, and that copy is granted. Copies older than [KEEP_MS] are removed
 * whenever a new one is made, and all of them when the app starts ([clear]).
 */
internal object PreviewShareCopies {
    const val FOLDER = "shared/preview-share"
    const val KEEP_MS = 60 * 60 * 1000L

    /** [input] (closed here) copied as [name] into a new private folder; returns the copy. */
    fun copy(cacheDir: File, input: InputStream, name: String, now: Long = System.currentTimeMillis()): File {
        val base = File(cacheDir, FOLDER)
        prune(base, now)
        val folder = File(base, UUID.randomUUID().toString()).apply { mkdirs() }
        val safe = name.substringAfterLast('/').takeUnless { it.isEmpty() || it == "." || it == ".." } ?: "preview"
        val target = File(folder, safe)
        input.use { source -> target.outputStream().use { source.copyTo(it) } }
        folder.setLastModified(now)
        return target
    }

    /** Removes every copy. At app start: nothing an earlier run granted stays readable. */
    fun clear(cacheDir: File) {
        GuestFolderFiles.deleteTree(File(cacheDir, FOLDER))
    }

    private fun prune(base: File, now: Long) {
        for (folder in base.listFiles().orEmpty()) {
            if (now - folder.lastModified() > KEEP_MS) GuestFolderFiles.deleteTree(folder)
        }
    }
}
