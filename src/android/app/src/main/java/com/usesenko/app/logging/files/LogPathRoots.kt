package com.usesenko.app.logging

import android.os.Environment
import com.usesenko.app.util.SecretRedaction
import com.usesenko.app.util.SecretRedaction.PathRoot

/**
 * The folders whose absolute host path a log line must not carry: the user's
 * shared storage and every connected folder. Every line that enters the log
 * file passes through [shown], whichever way it comes: the app's own logger,
 * the copy of the system log, captured standard output and error. It keeps
 * the path below such a folder and puts a label where the folder's own path
 * stood. The labels are fixed words: a connected folder's name is the user's
 * and is not logged either.
 */
object LogPathRoots {
    const val SHARED_STORAGE = "<shared-storage>"
    const val CONNECTED_FOLDER = "<connected-folder>"

    private val userFolder = Regex("/storage/emulated/(\\d+)/?")

    /**
     * The names one device gives the shared storage whose primary path is [primary], the views of the storage
     * daemon included, for the user that path belongs to (`/storage/emulated/10` is user 10's: `/data/media/10`,
     * `/mnt/user/10/…`). The user is 0 when the path does not say.
     */
    internal fun sharedNames(primary: String?): List<String> {
        val user = primary?.let { userFolder.matchEntire(it)?.groupValues?.get(1) } ?: "0"
        return listOfNotNull(primary) + listOf(
            "/storage/emulated/$user", "/sdcard", "/mnt/sdcard", "/storage/self/primary", "/data/media/$user",
            "/mnt/user/$user/primary", "/mnt/user/$user/emulated/$user", "/mnt/pass_through/$user/emulated/$user",
            "/mnt/runtime/default/emulated/$user", "/mnt/runtime/read/emulated/$user", "/mnt/runtime/write/emulated/$user",
            "/mnt/runtime/full/emulated/$user", "/mnt/shell/emulated/$user",
        ).distinct()
    }

    internal val defaultSharedStorage: () -> List<String> = {
        // Null under a plain JVM, where the platform class is a stub.
        sharedNames(runCatching { Environment.getExternalStorageDirectory()?.path }.getOrNull())
    }

    /** Where shared storage is; replaced by tests. */
    @Volatile internal var sharedStorage: () -> List<String> = defaultSharedStorage
        set(value) { field = value; invalidate() }

    /** The host paths of the connected folders as they are now; set once the folder store exists. */
    @Volatile var connectedFolders: () -> List<String> = { emptyList() }
        set(value) { field = value; invalidate() }

    /** Counts the changes of the folders; roots prepared while it moved are used once and not kept. */
    private val generation = java.util.concurrent.atomic.AtomicLong()

    /** The roots as [SecretRedaction.pathsUnderRoots] wants them, with the generation they were made in. */
    private class Prepared(val generation: Long, val roots: List<PathRoot>)
    @Volatile private var prepared: Prepared? = null

    /** The folders changed: the roots are prepared again for the next line. */
    fun invalidate() {
        generation.incrementAndGet()
        prepared = null
    }

    private fun roots(): List<PathRoot> {
        val started = generation.get()
        prepared?.takeIf { it.generation == started }?.let { return it.roots }
        val roots = build(emptyList())
        // A change that landed while these were made would be lost if they were kept: then the next line makes them again.
        synchronized(generation) { if (generation.get() == started) prepared = Prepared(started, roots) }
        return roots
    }

    /**
     * The labels with [moreConnected] counted as connected folders too, made once for the caller: a crash report
     * in the crash reporter's process, where no folder store sets [connectedFolders], passes the store's saved paths.
     */
    fun labeller(moreConnected: List<String>): (String) -> String {
        if (moreConnected.isEmpty()) return ::shown
        val roots = build(moreConnected)
        return { text -> if ('/' !in text) text else SecretRedaction.pathsUnderPreparedRoots(text, roots) }
    }

    private fun build(moreConnected: List<String>): List<PathRoot> {
        val shared = runCatching { sharedStorage() }.getOrDefault(emptyList()).map { it.trimEnd('/') }.filter { it.length > 1 }.distinct()
        val connected = (runCatching { connectedFolders() }.getOrDefault(emptyList()) + moreConnected).map { it.trimEnd('/') }.filter { it.length > 1 }.distinct()
        // A connected folder inside shared storage can be named through every other name of that storage.
        val everyName = connected.flatMap { path ->
            val below = shared.firstOrNull { path.startsWith("$it/") }?.let { path.substring(it.length) }
            if (below == null) listOf(path) else shared.map { it + below }
        }
        return SecretRedaction.preparedRoots(everyName.map { PathRoot(CONNECTED_FOLDER, it) } + shared.map { PathRoot(SHARED_STORAGE, it) })
    }

    /** [text] with every path under one of the folders shown relative to its label. */
    fun shown(text: String): String = if ('/' !in text) text else SecretRedaction.pathsUnderPreparedRoots(text, roots())
}
