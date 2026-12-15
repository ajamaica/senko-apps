package com.usesenko.app.sandbox

import android.os.ParcelFileDescriptor
import com.usesenko.app.sandbox.offload.FdFolder
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.nio.ByteBuffer
import java.nio.channels.Channels
import java.nio.channels.FileChannel
import java.nio.file.FileVisitResult
import java.nio.file.Files
import java.nio.file.LinkOption.NOFOLLOW_LINKS
import java.nio.file.Path
import java.nio.file.SimpleFileVisitor
import java.nio.file.StandardCopyOption
import java.nio.file.StandardOpenOption
import java.nio.file.attribute.BasicFileAttributes
import java.util.UUID

/**
 * Reads and writes of the app's own files inside folders the guest can also write: the shared
 * folders under `senko-global`, each chat's folders, connected folders. The guest can leave a
 * symbolic link at any name there, pointing at any app file, so nothing here follows one. A link
 * reads as missing, and a write puts a new regular file at the name (made under a random name in
 * the same folder, then renamed over it) instead of writing through what is there.
 *
 * [root] is the host folder the guest sees as a mount; it and the path to it are the app's own.
 * The folders between [root] and the file must be real folders. Reads ([read], [openInput],
 * [openChannel]) then open the file from the resolved [root] by descriptor on the device: each
 * folder through its parent's descriptor without following a link, the file without waiting
 * (O_NONBLOCK) and only as a regular file, so a link or FIFO swapped in after the checks is
 * refused. A [write] still works by path: its folder is checked, then the new file is made with
 * O_NOFOLLOW and renamed over the name; a folder below [root] swapped for a link between that
 * check and the write is not caught, so files kept directly in [root] are the safe ones to write.
 */
object GuestFolderFiles {
    /** The largest file [readBytes] returns by default. */
    const val READ_LIMIT: Long = 16L * 1024 * 1024

    /** Whether [file] is a regular file below [root], reached through real folders only. */
    fun isPlainFile(root: File, file: File): Boolean = realFoldersTo(root, file) && Files.isRegularFile(file.toPath(), NOFOLLOW_LINKS)

    /** Whether anything at all, a link included, is at [file]'s name. */
    fun isPresent(file: File): Boolean = Files.exists(file.toPath(), NOFOLLOW_LINKS)

    /** Whether the name is a symbolic link, without following it. */
    fun isLink(file: File): Boolean = Files.isSymbolicLink(file.toPath())

    /**
     * [file] opened for reading without following a link and without waiting on a FIFO ([openChannel]), or
     * null when it is not a plain file. The caller closes it.
     */
    fun openInput(root: File, file: File): InputStream? = openChannel(root, file)?.let { Channels.newInputStream(it) }

    /**
     * [file] opened for reading without following a link, as a channel whose size is the opened
     * file's (not whatever the name names later), or null when it is not a plain file. The caller
     * closes it. The name is checked first, then opened by [channelOpener] from [anchor] (the
     * resolved [root], by default resolved now): on the device one folder at a time, each through
     * its parent's descriptor without following a link, and the last name without waiting, kept
     * only when the open descriptor is a regular file. A link swapped in for the file or for any
     * folder below the anchor, or a FIFO, after the check is refused, never followed or waited on.
     * [afterCheck] runs between the two, for tests.
     */
    fun openChannel(root: File, file: File, anchor: File? = null, afterCheck: () -> Unit = {}): FileChannel? {
        if (!isPlainFile(root, file)) return null
        afterCheck()
        val names = namesBelow(root, file) ?: return null
        val base = anchor ?: runCatching { root.canonicalFile }.getOrNull() ?: return null
        // A descriptor that cannot be made (EMFILE) is a file not served, never an exception to the caller.
        return try { channelOpener.open(base, names) } catch (_: IOException) { null }
    }

    /** Opens the file [names] (folders, then the file's name) below the resolved folder [anchor]. */
    fun interface ChannelOpener {
        fun open(anchor: File, names: List<String>): FileChannel?
    }

    /**
     * How a checked name is opened: [pinnedChannel] on the device. On a desktop JVM, where
     * `android.system.Os` does nothing, [plainChannel] (tests).
     */
    @Volatile internal var channelOpener: ChannelOpener =
        if (FdFolder.available) ChannelOpener(::pinnedChannel) else ChannelOpener(::plainChannel)

    /**
     * The folders walked from [anchor] by descriptor ([FdFolder.openBelow]: no link, each a real
     * directory, ending where it should), then the name opened there with O_NONBLOCK, so a FIFO
     * cannot make the open wait for a writer, and O_NOFOLLOW, and kept only when fstat says it is
     * a regular file ([FdFolder.openRegular]). O_NONBLOCK stays set: it does not change reads of a
     * regular file, the only kind returned. Null otherwise.
     */
    internal fun pinnedChannel(anchor: File, names: List<String>): FileChannel? {
        if (names.isEmpty()) return null
        val folder = FdFolder.openBelow(anchor, names.dropLast(1).joinToString("/"), create = false) ?: return null
        val held = folder.use { it.openRegular(names.last()) } ?: return null
        return ParcelFileDescriptor.AutoCloseInputStream(held).channel
    }

    /** A plain NIO open by path without following a link at the last name, for hosts without `android.system.Os` (JVM tests). It can wait on a FIFO. */
    internal fun plainChannel(anchor: File, names: List<String>): FileChannel? = try {
        FileChannel.open(names.fold(anchor) { at, name -> File(at, name) }.toPath(), StandardOpenOption.READ, NOFOLLOW_LINKS)
    } catch (_: IOException) {
        null
    }

    /** [file]'s path below [root] as names, or null when it is not strictly below it. */
    private fun namesBelow(root: File, file: File): List<String>? {
        val base = root.absoluteFile.toPath().normalize()
        val path = file.absoluteFile.toPath().normalize()
        if (path == base || !path.startsWith(base)) return null
        return base.relativize(path).map { it.toString() }.filter { it.isNotEmpty() }
    }

    /** What a read found. Only [Bytes] carries content; the others say why there is none. */
    sealed interface Read {
        class Bytes(val bytes: ByteArray) : Read
        /** Nothing at the name (or the mount folder itself is missing). */
        data object Missing : Read
        /** A link at the name, or a folder on the way that is a link. Never followed. */
        data object Link : Read
        /** A regular file over the limit. It is there and holds data. */
        data object TooLarge : Read
        /** A folder or other non-file at the name, a path outside the root, or an I/O failure. */
        data object Unreadable : Read

        /**
         * True when the file is there and was not read: a write built from this read would
         * replace data nobody saw. A link is not such a case: it never held the app's data.
         */
        val blocksUpdate: Boolean get() = this == TooLarge || this == Unreadable
    }

    /**
     * [file]'s bytes, opened like [openChannel] (never through a link, never waiting on a FIFO swapped in
     * after the checks). [afterCheck] runs between the checks and the open, for tests.
     */
    fun read(root: File, file: File, limit: Long = READ_LIMIT, afterCheck: () -> Unit = {}): Read {
        pathProblem(root, file)?.let { return it }
        val path = file.toPath()
        val attributes = try {
            Files.readAttributes(path, BasicFileAttributes::class.java, NOFOLLOW_LINKS)
        } catch (_: java.nio.file.NoSuchFileException) {
            return Read.Missing
        } catch (_: IOException) {
            return Read.Unreadable
        }
        if (attributes.isSymbolicLink) return Read.Link
        if (!attributes.isRegularFile) return Read.Unreadable
        if (attributes.size() > limit) return Read.TooLarge
        afterCheck()
        val names = namesBelow(root, file) ?: return Read.Unreadable
        val base = runCatching { root.canonicalFile }.getOrNull() ?: return Read.Unreadable
        val channel = (try { channelOpener.open(base, names) } catch (_: IOException) { return Read.Unreadable }) ?: return when {
            Files.isSymbolicLink(path) -> Read.Link
            !Files.exists(path, NOFOLLOW_LINKS) -> Read.Missing
            else -> Read.Unreadable
        }
        return try {
            Channels.newInputStream(channel).use { input ->
                val output = ByteArrayOutputStream()
                val buffer = ByteArray(64 * 1024)
                var total = 0L
                while (true) {
                    val count = input.read(buffer)
                    if (count < 0) break
                    total += count
                    if (total > limit) return Read.TooLarge
                    output.write(buffer, 0, count)
                }
                Read.Bytes(output.toByteArray())
            }
        } catch (_: java.nio.file.NoSuchFileException) {
            Read.Missing
        } catch (_: java.nio.file.FileSystemException) {
            // O_NOFOLLOW met a link swapped in after the check (ELOOP).
            if (Files.isSymbolicLink(path)) Read.Link else Read.Unreadable
        } catch (_: IOException) {
            Read.Unreadable
        }
    }

    /** The bytes of [file], or null when it is missing, not a plain file, or larger than [limit]. */
    fun readBytes(root: File, file: File, limit: Long = READ_LIMIT): ByteArray? = (read(root, file, limit) as? Read.Bytes)?.bytes

    /**
     * The text a read-modify-write starts from: the file's text, or "" when nothing or a link is
     * there (a write then replaces the link). Throws [IOException] when the file is there but was
     * not read (too large, not a file, a failed read), so the caller does not rewrite it from empty.
     */
    fun readTextForUpdate(root: File, file: File, limit: Long = READ_LIMIT): String = when (val read = read(root, file, limit)) {
        is Read.Bytes -> read.bytes.toString(Charsets.UTF_8)
        Read.Missing, Read.Link -> ""
        Read.TooLarge -> throw IOException("${file.name} is too large to update")
        Read.Unreadable -> throw IOException("${file.name} could not be read")
    }

    fun readText(root: File, file: File, limit: Long = READ_LIMIT): String? = readBytes(root, file, limit)?.toString(Charsets.UTF_8)

    /**
     * Put [bytes] at [file]: a new file is made exclusively under a random name in the same
     * folder, written and synced, then renamed over the name. A link at the name is replaced,
     * never written through. Throws [IOException] when the folder is not a real folder below [root].
     */
    fun write(root: File, file: File, bytes: ByteArray) {
        val folder = file.absoluteFile.parentFile ?: throw IOException("No folder for ${file.name}")
        if (!realFoldersTo(root, file) || !Files.isDirectory(folder.toPath(), NOFOLLOW_LINKS)) {
            throw IOException("${file.name} is not in a plain folder")
        }
        val temporary = File(folder, ".${file.name}.${UUID.randomUUID()}.tmp").toPath()
        try {
            FileChannel.open(temporary, StandardOpenOption.CREATE_NEW, StandardOpenOption.WRITE, NOFOLLOW_LINKS).use { channel ->
                val buffer = ByteBuffer.wrap(bytes)
                while (buffer.hasRemaining()) channel.write(buffer)
                channel.force(true)
            }
            Files.move(temporary, file.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
        } finally {
            Files.deleteIfExists(temporary)
        }
    }

    fun writeText(root: File, file: File, text: String) = write(root, file, text.toByteArray(Charsets.UTF_8))

    /** Remove the name itself, a link included; never what a link points to. */
    fun delete(root: File, file: File): Boolean = try {
        realFoldersTo(root, file) && !Files.isDirectory(file.toPath(), NOFOLLOW_LINKS) && Files.deleteIfExists(file.toPath())
    } catch (_: IOException) {
        false
    }

    /**
     * Delete [folder] and everything below it without following a link: a link is removed as a
     * name and what it points to is left alone. Kotlin's `File.deleteRecursively` enters a linked
     * folder and empties it. True when nothing is left at [folder]'s name.
     */
    fun deleteTree(folder: File): Boolean {
        val start = folder.toPath()
        if (!Files.exists(start, NOFOLLOW_LINKS)) return true
        fun remove(path: Path) { try { Files.deleteIfExists(path) } catch (_: IOException) { } }
        try {
            Files.walkFileTree(start, object : SimpleFileVisitor<Path>() {
                override fun visitFile(file: Path, attrs: BasicFileAttributes): FileVisitResult { remove(file); return FileVisitResult.CONTINUE }
                override fun visitFileFailed(file: Path, exc: IOException): FileVisitResult { remove(file); return FileVisitResult.CONTINUE }
                override fun postVisitDirectory(dir: Path, exc: IOException?): FileVisitResult { remove(dir); return FileVisitResult.CONTINUE }
            })
        } catch (_: IOException) {
        }
        return !Files.exists(start, NOFOLLOW_LINKS)
    }

    /** What a link sweep did: links removed, and links that broke the rule but could not be removed. */
    data class Sweep(val removed: Int, val failed: Int) {
        operator fun plus(other: Sweep) = Sweep(removed + other.removed, failed + other.failed)
    }

    /**
     * The runtime's rule for a host link in a mount (`host_link_target`): relative, with `..` only
     * as a leading run no longer than [depth], the link's folder depth below the mount root, then
     * plain names. Such links stay inside the mount however they compose.
     */
    fun linkKeepsRule(depth: Int, target: String): Boolean {
        if (target.startsWith('/')) return false
        var up = 0
        var named = false
        for (part in target.split('/')) {
            when (part) {
                "", "." -> Unit
                ".." -> if (named) return false else up++
                else -> named = true
            }
        }
        return up <= depth
    }

    /**
     * Remove every link below the mount folder [root] that breaks [linkKeepsRule], never
     * following one (links to folders are not entered). For app-owned folders only.
     */
    fun removeRuleBreakingLinks(root: File): Sweep {
        val base = root.toPath()
        if (!Files.isDirectory(base, NOFOLLOW_LINKS)) return Sweep(0, 0)
        var removed = 0
        var failed = 0
        try {
            Files.walkFileTree(base, object : SimpleFileVisitor<Path>() {
                override fun visitFile(file: Path, attrs: BasicFileAttributes): FileVisitResult {
                    if (!attrs.isSymbolicLink) return FileVisitResult.CONTINUE
                    val folder = base.relativize(file.parent)
                    val depth = if (folder.toString().isEmpty()) 0 else folder.nameCount
                    val target = try { Files.readSymbolicLink(file).toString() } catch (_: IOException) { null }
                    if (target == null || !linkKeepsRule(depth, target)) {
                        try { Files.deleteIfExists(file); removed++ } catch (_: IOException) { failed++ }
                    }
                    return FileVisitResult.CONTINUE
                }
                override fun visitFileFailed(file: Path, exc: IOException): FileVisitResult = FileVisitResult.CONTINUE
            })
        } catch (_: IOException) {
        }
        return Sweep(removed, failed)
    }

    /** [file] is strictly below [root] and every folder from [root] down to its parent is a real folder. */
    private fun realFoldersTo(root: File, file: File): Boolean = pathProblem(root, file) == null

    /** Null when the path is fine; otherwise what a read of it should report. */
    private fun pathProblem(root: File, file: File): Read? {
        val base = root.absoluteFile.toPath().normalize()
        val path = file.absoluteFile.toPath().normalize()
        if (path == base || !path.startsWith(base) || path != file.absoluteFile.toPath()) return Read.Unreadable
        if (!Files.isDirectory(base, NOFOLLOW_LINKS)) return if (Files.exists(base, NOFOLLOW_LINKS)) Read.Unreadable else Read.Missing
        var current = base
        for (name in base.relativize(path.parent)) {
            if (name.toString().isEmpty()) continue
            current = current.resolve(name)
            if (Files.isSymbolicLink(current)) return Read.Link
            if (!Files.isDirectory(current, NOFOLLOW_LINKS)) return if (Files.exists(current, NOFOLLOW_LINKS)) Read.Unreadable else Read.Missing
        }
        return null
    }
}
