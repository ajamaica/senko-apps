package com.usesenko.app.office.core

import java.io.Closeable
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.nio.file.FileAlreadyExistsException
import java.nio.file.Files
import java.nio.file.LinkOption
import java.nio.file.StandardCopyOption
import java.nio.file.StandardOpenOption

/** A file over the size a reader or a copy allows (checked from the file's size before reading where it can be). */
class TooLargeException(name: String) : IOException("$name is too large")

/**
 * A folder `senko-docs` reads and writes in: Documents, or an export's folder. It is pinned
 * when opened, and every later step names an entry relative to it, never the folder's path
 * again. On the device that is a directory descriptor (DocsOffloadHandler's FdFolder): a
 * link the guest swaps in for the folder, or a parent, after it was opened is never followed.
 * Entries are never followed either: a link at an entry is read as a link, deleted as one and
 * replaced by a rename. [PathFolder] is the plain-path version for tests and for hosts without
 * descriptors.
 */
interface DocsFolder : Closeable {
    enum class Kind { FILE, DIRECTORY, LINK, OTHER }

    /** Where the folder really is (checked when it was opened). */
    val path: File

    fun list(): List<String>

    /** What [name] is, without following a link; null when there is nothing. */
    fun kind(name: String): Kind?

    /** The real file a link [name] in this folder points to, or null. */
    fun linkTarget(name: String): File?

    /** The bytes of regular file [name] (never through a link), at most [limit]; else an IOException. */
    fun read(name: String, limit: Long): ByteArray

    /** Creates [name], which must not exist (no link is followed), with [bytes], synced to disk. */
    fun create(name: String, bytes: ByteArray)

    /** Removes the entry [name] (a link is removed, not its target). */
    fun delete(name: String)

    /** Regular file [name] opened for reading, never through a link; the caller closes it. Else an IOException. */
    fun input(name: String): InputStream = read(name, Long.MAX_VALUE).inputStream()

    /**
     * Creates [name], which must not exist (no link is followed), with what [source] holds, copied as it
     * is read, synced to disk; an IOException past [limit] bytes, and nothing is left at [name] then.
     */
    fun create(name: String, source: InputStream, limit: Long) {
        val bytes = source.readBytes()
        if (bytes.size > limit) throw TooLargeException(name)
        create(name, bytes)
    }

    /** Renames [from] to [to], replacing what is at [to] (a link there is replaced, not followed). */
    fun rename(from: String, to: String)

    /**
     * Gives [from] the name [to] only when nothing is at [to]: [to] is first claimed with an exclusive
     * create of an empty file ([create]: no link followed, a FileAlreadyExistsException when anything is
     * there), then [from] is renamed over that placeholder. When the rename fails the placeholder is
     * removed. Nothing already at [to] is ever replaced.
     */
    fun claimThenMove(from: String, to: String) {
        create(to, ByteArray(0))
        try {
            rename(from, to)
        } catch (e: Exception) {
            runCatching { delete(to) }
            throw e
        }
    }
}

/** [DocsFolder] by path: for tests and hosts without descriptors. It doesn't pin the folder. */
class PathFolder(override val path: File) : DocsFolder {
    private fun at(name: String) = File(path, name).toPath()

    override fun list(): List<String> = path.list()?.toList() ?: throw IOException("Can't list $path")

    override fun kind(name: String): DocsFolder.Kind? {
        val p = at(name)
        return when {
            Files.isSymbolicLink(p) -> DocsFolder.Kind.LINK
            !Files.exists(p, LinkOption.NOFOLLOW_LINKS) -> null
            Files.isRegularFile(p, LinkOption.NOFOLLOW_LINKS) -> DocsFolder.Kind.FILE
            Files.isDirectory(p, LinkOption.NOFOLLOW_LINKS) -> DocsFolder.Kind.DIRECTORY
            else -> DocsFolder.Kind.OTHER
        }
    }

    override fun linkTarget(name: String): File? = try {
        File(path, name).canonicalFile
    } catch (e: IOException) {
        null
    }

    override fun read(name: String, limit: Long): ByteArray {
        if (kind(name) != DocsFolder.Kind.FILE) throw IOException("$name is not a file")
        if (Files.size(at(name)) > limit) throw TooLargeException(name)
        return Files.readAllBytes(at(name))
    }

    override fun create(name: String, bytes: ByteArray) {
        if (kind(name) != null) throw FileAlreadyExistsException(name)
        try {
            Files.newOutputStream(at(name), StandardOpenOption.CREATE_NEW, StandardOpenOption.WRITE, LinkOption.NOFOLLOW_LINKS)
                .use { it.write(bytes) }
        } catch (e: IOException) {
            if (e !is FileAlreadyExistsException) runCatching { Files.deleteIfExists(at(name)) }
            throw e
        }
    }

    override fun input(name: String): InputStream {
        if (kind(name) != DocsFolder.Kind.FILE) throw IOException("$name is not a file")
        return Files.newInputStream(at(name), StandardOpenOption.READ, LinkOption.NOFOLLOW_LINKS)
    }

    override fun create(name: String, source: InputStream, limit: Long) {
        if (kind(name) != null) throw FileAlreadyExistsException(name)
        try {
            Files.newOutputStream(at(name), StandardOpenOption.CREATE_NEW, StandardOpenOption.WRITE, LinkOption.NOFOLLOW_LINKS).use { out ->
                copyCounted(source, limit, name) { chunk, count -> out.write(chunk, 0, count) }
            }
        } catch (e: IOException) {
            if (e !is FileAlreadyExistsException) runCatching { Files.deleteIfExists(at(name)) }
            throw e
        }
    }

    override fun delete(name: String) = Files.delete(at(name))

    override fun rename(from: String, to: String) {
        Files.move(at(from), at(to), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
    }

    override fun close() = Unit

    companion object {
        /** Opens [folder] (resolved) when it is a directory. Nothing is pinned: the device's folder checks where it really is. */
        fun open(folder: File): DocsFolder? = try {
            folder.canonicalFile.takeIf { it.isDirectory }?.let(::PathFolder)
        } catch (e: IOException) {
            null
        }
    }
}

/** Copies [source] in 64 KiB chunks to [write], counting: an IOException once more than [limit] bytes came. */
internal inline fun copyCounted(source: InputStream, limit: Long, name: String, write: (ByteArray, Int) -> Unit) {
    val chunk = ByteArray(64 * 1024)
    var total = 0L
    while (true) {
        val count = source.read(chunk)
        if (count < 0) break
        total += count
        if (total > limit) throw TooLargeException(name)
        write(chunk, count)
    }
}
