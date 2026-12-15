package com.usesenko.app.office.core

import androidx.annotation.VisibleForTesting
import com.usesenko.app.sandbox.offload.FdFolder
import java.io.File
import java.nio.file.Files
import java.util.UUID

/**
 * An Office file's stable id (phase 3 plan, stable ids; phase 5 for Docs, ruling R1): a UUID in one of the file's extended
 * attributes ([idKey]), as Slides keeps its deck id (`user.senko.deck.id`, DeckModel.projectID). A rename, or a move within
 * the documents folder, keeps it, so an Ask Senko chat still finds its file. Senko's own saves replace the file
 * (atomically), which drops the attributes, so they put it back ([keeping], [write]).
 *
 * A copy made outside Senko (a file manager's Duplicate, `cp -p`) can carry the attributes too. The id is stamped with the
 * file's inode ([inodeKey]), which a rename keeps and a copy never has. A stamp naming another inode marks a copy only when
 * another file of this kind in the folder carries the same id with a matching stamp (the original); a lone file whose inode
 * changed (a restore, another app's safe-save that kept the attributes) keeps its id and is stamped again.
 *
 * Storage that can't hold extended attributes gets an id from the file's name ([nameId]), as Slides does: stable until a
 * rename. Shared by SheetsDocumentId (`user.senko.sheet.*`) and DocsDocumentId (`user.senko.doc.*`); [isDocument] says
 * which files in a folder are this kind's. With [folders], the documents are folders instead ([codeProjects]: a Code
 * project's id on its folder, the same rules). iOS twin: Office/Core/OfficeDocumentID.swift.
 */
class OfficeDocumentId private constructor(
    val idKey: String,
    val inodeKey: String,
    private val folders: Boolean,
    private val isDocument: (String) -> Boolean,
) {
    /** Ids on files; [isDocument] says which file names are this kind's. */
    constructor(idKey: String, inodeKey: String, isDocument: (String) -> Boolean) : this(idKey, inodeKey, false, isDocument)

    /** How the attributes and the inode are read and written: `android.system.Os` on the device; tests swap in NIO. */
    interface FileAttributes {
        fun read(file: File, name: String): String?
        fun write(file: File, name: String, value: String): Boolean
        fun remove(file: File, name: String)
        fun inode(file: File): Long?
    }

    /**
     * The device's: getxattr / setxattr / removexattr and fstat's inode, all on the file as opened inside its
     * folder pinned by descriptor ([FdFolder]: no link at the folder or the file, a regular file only), through
     * the open descriptor's `/proc/self/fd/<n>` path. A link left at the name or in place of the folder is
     * never followed, so an id never lands on another file; such a file reads as having none.
     */
    object OsAttributes : FileAttributes {
        override fun read(file: File, name: String): String? = opened(file) { path, _ ->
            android.system.Os.getxattr(path, name)?.toString(Charsets.UTF_8)
        }

        override fun write(file: File, name: String, value: String): Boolean = opened(file) { path, _ ->
            android.system.Os.setxattr(path, name, value.toByteArray(Charsets.UTF_8), 0)
            true
        } ?: false

        override fun remove(file: File, name: String) {
            opened(file) { path, _ -> android.system.Os.removexattr(path, name) }
        }

        override fun inode(file: File): Long? = opened(file) { _, held -> android.system.Os.fstat(held.fileDescriptor).st_ino }?.takeIf { it != 0L }

        /** [block] on [file] opened as above, or null when it cannot be (or [block] fails). */
        private fun <T> opened(file: File, block: (String, android.os.ParcelFileDescriptor) -> T): T? = runCatching {
            val parent = file.absoluteFile.parentFile ?: return@runCatching null
            val above = parent.parentFile?.canonicalFile ?: return@runCatching null
            val held = FdFolder.open(File(above, parent.name))?.use { it.openRegular(file.name) } ?: return@runCatching null
            held.use { block("/proc/self/fd/${it.fd}", it) }
        }.getOrNull()
    }

    /** The id on [file] when it is this file's own (not a copy's), else null. Assigns and stamps nothing. */
    fun stored(file: File): String? {
        val id = rawId(file) ?: return null
        if (stampMatches(file)) return id
        // A stale stamp: a copy only when the original, stamped right, sits beside it.
        val mine = key(file)
        val folder = file.parentFile ?: return id
        val original = documents(folder).any { key(it) != mine && rawId(it) == id && hasStamp(it) && stampMatches(it) }
        return if (original) null else id
    }

    /** Writes [id] on [file], stamped with its inode; false when the file system refuses. */
    fun store(id: String, file: File): Boolean {
        if (!attributes.write(file, idKey, id)) return false
        attributes.inode(file)?.let { attributes.write(file, inodeKey, it.toString()) }
        return true
    }

    /**
     * [file]'s id: assigned now when it has none or carries a copied one, and stamped with the file's inode now. When the
     * attribute can't be written, the id comes from the name ([nameId]): the chat works, and finds the file again until
     * it is renamed.
     */
    fun id(file: File): String {
        stored(file)?.let { id ->
            if (!hasStamp(file) || !stampMatches(file)) store(id, file)
            return id
        }
        val id = UUID.randomUUID().toString()
        return if (store(id, file)) id else nameId(file)
    }

    /**
     * The file of this kind carrying [id] directly in [folder], wherever its name has moved there. A plain read of the
     * folder: no id is assigned or stamped, and a copy is never taken for it. A file without an id answers to its name's
     * id: on storage without attributes that is the id [id] gave it.
     */
    fun fileFor(id: String, folder: File): File? =
        documents(folder).sortedBy { it.name }.firstOrNull { f ->
            val stored = stored(f)
            stored == id || (stored == null && rawId(f) == null && nameId(f) == id)
        }

    /** The document now lives at [to]: its id moves there, and [from] lets it go. */
    fun transfer(from: File, to: File) {
        val id = stored(from) ?: return
        if (!store(id, to)) return
        attributes.remove(from, idKey)
        attributes.remove(from, inodeKey)
    }

    /** Runs [write] (an atomic replace of [file], which drops its attributes) and puts [file]'s id back on it. */
    fun <T> keeping(file: File, write: () -> T): T {
        val id = stored(file)
        val result = write()
        if (id != null) store(id, file)
        return result
    }

    /**
     * Writes [bytes] over [file] atomically (a new hidden file renamed into place, never through a link:
     * [DocumentStore.overwrite]) and puts its id back on it.
     */
    fun write(bytes: ByteArray, file: File) = keeping(file) { DocumentStore.overwriteInPlace(file, bytes) }

    /** The id of a file whose storage holds no attributes: from its name, as DeckModel.nameID. */
    fun nameId(file: File): String = UUID.nameUUIDFromBytes(file.name.toByteArray(Charsets.UTF_8)).toString()

    /** Tests: stamps [file] with an inode it doesn't have (as after a restore). */
    @VisibleForTesting
    fun stampWrongInodeForTesting(file: File) {
        attributes.write(file, inodeKey, "1")
    }

    private fun rawId(file: File): String? =
        attributes.read(file, idKey)?.trim()?.takeIf { runCatching { UUID.fromString(it) }.isSuccess }

    private fun hasStamp(file: File): Boolean = attributes.read(file, inodeKey) != null

    /** No stamp (written before stamps, or by a tool that only set the id) counts as matching. */
    private fun stampMatches(file: File): Boolean {
        val stamp = attributes.read(file, inodeKey) ?: return true
        return stamp == attributes.inode(file)?.toString()
    }

    private fun key(file: File): String = runCatching { file.canonicalPath }.getOrDefault(file.path)

    /**
     * This kind's documents directly in [folder], never a link or a hidden entry (a save temp): regular files, or with
     * [folders] directories.
     */
    private fun documents(folder: File): List<File> =
        folder.listFiles().orEmpty().filter {
            !it.name.startsWith(".") && isDocument(it.name) && (if (folders) it.isDirectory else it.isFile) &&
                !Files.isSymbolicLink(it.toPath())
        }

    companion object {
        /** The attributes every kind reads and writes through (one switch for tests). */
        @VisibleForTesting
        @Volatile
        var attributes: FileAttributes = OsAttributes

        /** Word documents: `user.senko.doc.id`, stamped `user.senko.doc.inode` (iOS `com.usesenko.doc.*`). */
        val docs = OfficeDocumentId("user.senko.doc.id", "user.senko.doc.inode") { it.endsWith(".docx", ignoreCase = true) }

        /**
         * Senko Code projects: `user.senko.code.id` on the project's folder, stamped `user.senko.code.inode` (iOS
         * `com.usesenko.code.*`). Every visible folder in a parent counts when telling a copy from the original.
         */
        val codeProjects = OfficeDocumentId("user.senko.code.id", "user.senko.code.inode", folders = true) { true }
    }
}
