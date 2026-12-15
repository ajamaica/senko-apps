package com.usesenko.app.decks

import com.usesenko.app.office.core.DocsFolder
import com.usesenko.app.office.core.DocumentStore
import com.usesenko.app.sandbox.offload.FdFolder
import java.io.File

/**
 * Slides' presentation files (one `.deckcraft` file each) in the Office Documents folder, which the guest can change
 * (`/var/senko/shared/Documents`). Every save, create, duplicate and delete goes through [DocumentStore], as Docs and
 * Sheets do: the folder is opened once as a directory descriptor and the bytes go to a hidden file made inside it
 * without following a link, then take the name in one rename, so a link swapped in for the folder is never used. The
 * deck's id ([stamp]) is put on the hidden file inside that folder before it takes the name. A deck is read the same
 * way ([read]). Rename is [DocumentStore.rename].
 */
class DeckFiles(
    val root: File,
    val store: DocumentStore = DocumentStore(root),
    /** The largest presentation Slides reads or copies (128 MiB, as an import). */
    private val maxBytes: Long = MAX_DECK_BYTES,
    private val stamp: (DocsFolder, String, String) -> Unit = ::stampId,
) {
    /** Replaces [file]'s bytes with [bytes], keeping its [id] on the new file. */
    fun save(file: File, bytes: ByteArray, id: String?) =
        store.overwrite(file, bytes) { folder, temp -> id?.let { stamp(folder, temp, it) } }

    /** A new presentation named after [title] ("Title 2" when taken), with [id] on it. */
    fun create(title: String, bytes: ByteArray, id: String): File =
        store.create(title, bytes, DeckModel.EXTENSION) { folder, temp -> stamp(folder, temp, id) }

    /** "[file] copy", streamed inside the pinned folder, with its own [id]. */
    fun duplicate(file: File, id: String): File = store.duplicate(file, { folder, temp -> stamp(folder, temp, id) }, maxBytes)

    /**
     * [file]'s bytes for the engine, read inside the pinned folder without following a link ([DocumentStore.read]);
     * a file over [maxBytes] is refused from its size before any byte is read ([com.usesenko.app.office.core.TooLargeException]).
     */
    fun read(file: File): ByteArray = store.read(file, maxBytes)

    /** Removes [file]'s name inside the pinned folder (a link is removed, never what it points to). */
    fun delete(file: File) = store.delete(file)

    companion object {
        const val MAX_DECK_BYTES: Long = 128L * 1024 * 1024

        /**
         * The device's: the deck id attribute set on [name] as opened inside [folder]'s descriptor (no link followed,
         * a regular file), through its `/proc/self/fd/<n>` path. Without descriptors (JVM) or extended attributes
         * nothing is set, and the listing gives the deck a name-based id, as before.
         */
        fun stampId(folder: DocsFolder, name: String, id: String) {
            val held = (folder as? FdFolder)?.openRegular(name) ?: return
            held.use { runCatching { DeckModel.setProjectID(File("/proc/self/fd/${it.fd}"), id) } }
        }
    }
}
