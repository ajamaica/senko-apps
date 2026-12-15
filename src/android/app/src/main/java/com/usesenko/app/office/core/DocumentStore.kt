package com.usesenko.app.office.core

import com.usesenko.app.sandbox.offload.FdFolder
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.LinkOption
import java.util.UUID

/**
 * A step on a new file's hidden name, inside the pinned folder, before it takes its name ([DocumentStore.overwrite],
 * create, duplicate; Slides puts the deck's id on it there). A failure removes the hidden file and fails the write.
 */
typealias Prepare = (DocsFolder, String) -> Unit

/** One document on the Documents screen. */
data class DocSummary(val file: File, val title: String, val modifiedMs: Long)

/**
 * The Documents folder (design spec §6): listing, creating from templates,
 * importing, renaming, duplicating and deleting `.docx` files, and the spreadsheets
 * (`.xlsx`, `.xlsm`, `.csv`, `.tsv`) beside them. iOS mirror: DocumentStore.swift.
 *
 * The guest can change this folder (`/var/senko/shared/Documents`), so a write is made inside the folder
 * [pin] opened, never by its path again: on the device a directory descriptor ([FdFolder]), which a link
 * swapped in for the folder afterwards cannot move.
 */
class DocumentStore(val root: File, private val pin: (File) -> DocsFolder? = ::pinFolder) {
    /** Newest first; hidden files (save temps), folders and non-.docx files are skipped. */
    fun list(): List<DocSummary> = listing(DOC_EXTENSIONS)

    /** The spreadsheets, newest first, by the same rules as [list]. */
    fun listSheets(): List<DocSummary> = listing(SHEET_EXTENSIONS)

    /**
     * The regular files of the pinned folder (a link at an entry is not a document): nothing when a link sits in
     * place of the folder, since its target's files are not documents. Dates are read by path.
     */
    private fun listing(extensions: Set<String>): List<DocSummary> {
        if (Files.isSymbolicLink(root.toPath())) return emptyList()
        ensureRoot()
        val names = try {
            pinned().use { folder ->
                folder.list().filter { name ->
                    !name.startsWith(".") && File(name).extension.lowercase() in extensions && folder.kind(name) == DocsFolder.Kind.FILE
                }
            }
        } catch (_: IOException) {
            return emptyList()
        }
        return names.map { File(root, it) }
            .map { DocSummary(it, it.nameWithoutExtension, it.lastModified()) }
            .sortedWith(compareByDescending<DocSummary> { it.modifiedMs }.thenBy { it.title }.thenBy { it.file.name })
    }

    /** A new document from a template's bytes (a `.docx` from src/shared/docs/templates), or a
     *  new file of another [extension] (a blank `.xlsx`). */
    fun create(title: String, template: ByteArray, extension: String = "docx", prepare: Prepare = NOTHING): File {
        ensureRoot()
        val file = uniqueFile(title, extension = extension)
        place(file, prepare) { folder, temp -> folder.create(temp, template) }
        return file
    }

    /**
     * Copies a picked file in as-is under a unique name with its own [extension]; the caller has
     * already checked it opens (spreadsheets are checked by the Sheets engine).
     */
    fun importChecked(source: File, extension: String): File {
        ensureRoot()
        val file = uniqueFile(source.nameWithoutExtension, extension = extension)
        place(file) { folder, temp -> source.inputStream().use { folder.create(temp, it, MAX_COPY_BYTES) } }
        return file
    }

    /**
     * Replaces [file]'s bytes atomically, never through a link: the guest can change this folder
     * (`/var/senko/shared/Documents`). [file] must sit directly in [root] (by the app's path either as
     * given or resolved), and [root] must still be a real folder, not a link left in its place. The folder is
     * pinned once ([pin]) and every step is made inside it: the bytes go to a new hidden file made without
     * following a link, which one rename puts over the name, so a link at the name is replaced, not followed,
     * and a link swapped in for the folder after the pin is never used. An [IOException] otherwise, and nothing
     * is written. [prepare] runs on the hidden file, inside the pinned folder, before it takes the name.
     */
    fun overwrite(file: File, bytes: ByteArray, prepare: Prepare = NOTHING) {
        inRoot(file)
        pinned().use { folder ->
            val temp = ".${UUID.randomUUID()}.tmp"
            folder.create(temp, bytes)
            try {
                prepare(folder, temp)
                folder.rename(temp, file.name)
            } catch (e: Exception) {
                runCatching { folder.delete(temp) }
                throw e
            }
        }
    }

    /**
     * [file]'s bytes for an editor to open, read inside the pinned folder ([pin]) without following a link: [file]
     * must sit directly in [root], [root] must be a real folder (not a link left in its place), and the entry must
     * be a regular file, at most [MAX_COPY_BYTES]. On the device the bytes come from the descriptor opened with
     * `O_NOFOLLOW` in the folder's descriptor ([FdFolder.read]). An [IOException] otherwise: the editor shows that
     * it couldn't open the file.
     */
    fun read(file: File, limit: Long = MAX_COPY_BYTES): ByteArray {
        inRoot(file)
        // The size is checked on the open descriptor (fstat) before anything is read: a file over [limit] is refused
        // unread ([TooLargeException]).
        return pinned().use { it.read(file.name, limit) }
    }

    /** [root] spelled from its parent's resolved path: the path a pinned descriptor reports. */
    private fun resolvedRoot(): File {
        val above = root.absoluteFile.parentFile?.canonicalFile ?: throw IOException("No folder above ${root.name}")
        return File(above, root.name)
    }

    /** [root] opened by [pin]; an [IOException] when it is not a real folder (a link, missing). */
    private fun pinned(): DocsFolder = pin(resolvedRoot()) ?: throw IOException("${root.name} is not a plain folder")

    /** Copies a picked document in, once the caller opened it in WordCraft, so a bad file never enters the list. */
    fun importCopy(source: File): File {
        ensureRoot()
        val file = uniqueFile(source.nameWithoutExtension)
        place(file) { folder, temp -> source.inputStream().use { folder.create(temp, it, MAX_COPY_BYTES) } }
        return file
    }

    /** Renames [file] inside the pinned folder; another document is never replaced. */
    fun rename(file: File, title: String): File {
        inRoot(file)
        val extension = file.extension.lowercase()
        val clean = sanitized(title, extension)
        if (clean == file.nameWithoutExtension) return file
        // The document's own name doesn't count as taken, so "report" -> "Report" works.
        val target = uniqueFile(clean, ignoring = file, extension = extension)
        // The title can resolve back to this same file ("Report 2" -> "Report" while "Report" exists).
        if (target.name == file.name) return file
        pinned().use { folder ->
            try {
                folder.claimThenMove(file.name, target.name)
            } catch (taken: java.nio.file.FileAlreadyExistsException) {
                // A case-only rename on a case-insensitive filesystem, where target is this same file:
                // go through a temporary name, and put the document back if the second step fails.
                // Anything else at the name is never replaced.
                if (!target.name.equals(file.name, ignoreCase = true)) throw taken
                val temp = ".${UUID.randomUUID()}.tmp"
                folder.claimThenMove(file.name, temp)
                try {
                    folder.claimThenMove(temp, target.name)
                } catch (e: Exception) {
                    try {
                        folder.claimThenMove(temp, file.name)
                    } catch (rollback: Exception) {
                        // Both moves failed: the document now lives at the temp name; say where.
                        e.addSuppressed(rollback)
                        throw IOException("Rename failed; the document is saved as ${File(root, temp).path}", e)
                    }
                    throw e
                }
            }
        }
        return target
    }

    fun duplicate(file: File, prepare: Prepare = NOTHING, limit: Long = MAX_COPY_BYTES): File {
        inRoot(file)
        val target = uniqueFile(file.nameWithoutExtension + " copy", extension = file.extension.lowercase())
        place(target, prepare) { folder, temp -> folder.input(file.name).use { folder.create(temp, it, limit) } }
        return target
    }

    /** Removes [file]'s name inside the pinned folder (a link is removed, never what it points to). */
    fun delete(file: File) {
        inRoot(file)
        pinned().use { folder ->
            if (folder.kind(file.name) == DocsFolder.Kind.DIRECTORY) throw IOException("Could not delete ${file.name}")
            folder.delete(file.name)
        }
    }

    /** "Title.docx", or "Title 2.docx", "Title 3.docx"… if taken (case-insensitive); the same
     *  for another [extension] ("Spreadsheet.xlsx", "Spreadsheet 2.xlsx"…). */
    fun uniqueFile(title: String, ignoring: File? = null, extension: String = "docx"): File {
        val base = sanitized(title, extension)
        val taken = root.list().orEmpty().map { it.lowercase() }.toMutableSet()
        ignoring?.let { taken.remove(it.name.lowercase()) }
        var name = base
        var counter = 2
        while ("$name.$extension".lowercase() in taken) {
            name = "$base $counter"
            counter++
        }
        return File(root, "$name.$extension")
    }

    /**
     * Writes a hidden temp file inside the pinned folder ([write] makes it, streaming) and then puts it in place there: a
     * failed write never leaves a partial document, and the temp file takes the name only when nothing is
     * there ([DocsFolder.claimThenMove]: the name claimed by an exclusive create, then the temp file renamed
     * over that placeholder), so an existing document (or anything else at the name, a
     * link included) is never replaced. The new file is dated now. Nothing goes through a link left in
     * place of the folder. [prepare] runs on the hidden file before it takes the name.
     */
    private fun place(target: File, prepare: Prepare = NOTHING, write: (DocsFolder, String) -> Unit) {
        pinned().use { folder ->
            val temp = ".${UUID.randomUUID()}.tmp"
            write(folder, temp)
            try {
                prepare(folder, temp)
                folder.claimThenMove(temp, target.name)
            } catch (e: Exception) {
                runCatching { folder.delete(temp) }
                throw e
            }
        }
    }

    /** An [IOException] unless [file] sits directly in [root] (by the given or the resolved spelling). */
    private fun inRoot(file: File) {
        val parent = file.absoluteFile.parentFile
        if (parent != root.absoluteFile && parent != resolvedRoot()) throw IOException("${file.name} is not in ${root.name}")
    }

    private fun ensureRoot() {
        if (!root.isDirectory && !root.mkdirs()) throw IOException("Could not create ${root.path}")
    }

    companion object {
        /** No [Prepare] step. */
        private val NOTHING: Prepare = { _, _ -> }

        /**
         * The device's pin: [FdFolder.open] (no link at the folder, its descriptor names [folder]). Without
         * descriptors (JVM tests) a [PathFolder], after the same no-link check made by path.
         */
        fun pinFolder(folder: File): DocsFolder? = if (FdFolder.available) FdFolder.open(folder) else {
            val path = folder.toPath()
            if (Files.isSymbolicLink(path) || !Files.isDirectory(path, LinkOption.NOFOLLOW_LINKS)) null else PathFolder(folder)
        }

        /** [read] for a file whose store is not at hand: its own folder is the store's. */
        fun readInPlace(file: File): ByteArray =
            DocumentStore(file.absoluteFile.parentFile ?: throw IOException("No folder for ${file.name}")).read(file)

        /** [overwrite] for a file whose store is not at hand: its own folder is the store's. */
        fun overwriteInPlace(file: File, bytes: ByteArray) =
            DocumentStore(file.absoluteFile.parentFile ?: throw IOException("No folder for ${file.name}")).overwrite(file, bytes)

        const val MAX_TITLE_CODE_POINTS = 120

        /** The largest document Duplicate and Import copy (streamed, counted as it is copied). */
        const val MAX_COPY_BYTES: Long = 512L * 1024 * 1024

        /** Filesystems such as ext4 allow 255 bytes per name; this leaves room for " NNN.docx". */
        const val MAX_TITLE_BYTES = 200

        val DOC_EXTENSIONS = setOf("docx")

        /** What the Sheets list shows and New Spreadsheet, Import and "Open in" accept (TSV since R5). */
        val SHEET_EXTENSIONS = setOf("xlsx", "xlsm", "csv", "tsv", "xls", "xlt")

        /**
         * SPEC.md "Documents folder", steps 1-7, on Unicode code points so that
         * iOS (DocumentStore.swift) produces the same name for the same title.
         */
        fun sanitized(title: String, extension: String = "docx"): String {
            var cps = title.codePoints().map { cp ->
                when (cp) {
                    0x2F, 0x3A, 0x5C, in 0x00..0x1F, in 0x7F..0x9F, 0x2028, 0x2029 -> '-'.code
                    else -> cp
                }
            }.toArray().toList()
            cps = strip(cps)
            val suffix = ".$extension".lowercase()
            if (cps.size >= suffix.length && String(cps.takeLast(suffix.length).toIntArray(), 0, suffix.length).lowercase() == suffix) {
                cps = cps.dropLast(suffix.length)
            }
            cps = cps.take(MAX_TITLE_CODE_POINTS)
            var bytes = 0
            cps = cps.takeWhile { cp ->
                bytes += utf8Length(cp)
                bytes <= MAX_TITLE_BYTES
            }
            cps = strip(cps)
            return if (cps.isEmpty()) "Untitled" else String(cps.toIntArray(), 0, cps.size)
        }

        /**
         * Drops leading spaces and dots and trailing spaces, where a space is
         * general category Zs (tabs and newlines were already replaced by "-").
         */
        private fun strip(cps: List<Int>): List<Int> =
            cps.dropWhile { it == '.'.code || isSpace(it) }.dropLastWhile { isSpace(it) }

        private fun isSpace(cp: Int) = Character.getType(cp) == Character.SPACE_SEPARATOR.toInt()

        private fun utf8Length(cp: Int) = when {
            cp < 0x80 -> 1
            cp < 0x800 -> 2
            cp < 0x10000 -> 3
            else -> 4
        }
    }
}
