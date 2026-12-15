package com.usesenko.app.publish

import android.os.Build
import android.os.ParcelFileDescriptor
import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import java.io.File
import java.io.FileDescriptor
import java.io.IOException

/**
 * One opened directory of the folder being published. Everything under the folder is reached
 * from the opened root through these calls and never by walking a path from the top again, so a
 * folder swapped for a link while the pack runs is not followed.
 *
 * Production uses [DescriptorPublishDirectory] and nothing else. The only other implementation
 * lives in the unit tests (`NioPublishDirectory`), because `android.system.Os` does not exist on
 * the machine that runs them; it is not compiled into the app, so there is no fallback to it.
 *
 * Any [IOException] means the folder is not what it was a moment ago.
 */
internal interface PublishDirectory : AutoCloseable {
    enum class Kind { FILE, DIRECTORY, LINK, OTHER }

    /** [modified] is in nanoseconds where the system gives them. */
    data class Stat(val kind: Kind, val size: Long, val modified: Long)

    class Contents(val before: Stat, val data: ByteArray, val after: Stat)

    /** The names in this directory, listed afresh on every call. */
    fun names(): List<String>

    /** What [name] is, without following it if it is a link and without opening it. */
    fun stat(name: String): Stat

    /** [name] opened as a directory, or null when what was opened is not one (a link included). */
    fun directory(name: String): PublishDirectory?

    /**
     * [name] opened without waiting and without following a link, then checked on the open file
     * itself. Null when it is not a regular file; nothing is read from it then. At most
     * [limit] bytes are read.
     */
    fun read(name: String, limit: Int): Contents?
}

/**
 * The device implementation, on file descriptors.
 *
 * A directory is held as an open descriptor. A child is opened as `/proc/self/fd/<descriptor>/<name>`
 * with `O_NOFOLLOW`: the kernel starts from the directory the descriptor holds, wherever it now
 * sits in the tree and whatever its old path now names, and refuses a link in the last step. The
 * listing is read from `/proc/self/fd/<descriptor>` for the same reason. What was opened is then
 * checked with `fstat`, which cannot be raced: it describes the open file, not a name.
 */
internal class DescriptorPublishDirectory private constructor(private val holder: ParcelFileDescriptor) : PublishDirectory {
    private val base = "/proc/self/fd/${holder.fd}"

    override fun names(): List<String> = File(base).list()?.toList() ?: throw IOException("Cannot list the folder")

    override fun stat(name: String): PublishDirectory.Stat = system { describe(Os.lstat(child(name))) }

    override fun directory(name: String): PublishDirectory? = descriptor(child(name))?.let(::adopt)

    override fun read(name: String, limit: Int): PublishDirectory.Contents? {
        val descriptor = descriptor(child(name)) ?: return null
        try {
            val before = system { describe(Os.fstat(descriptor)) }
            if (before.kind != PublishDirectory.Kind.FILE) return null
            val buffer = ByteArray(limit)
            var count = 0
            while (count < limit) {
                val read = system { Os.read(descriptor, buffer, count, limit - count) }
                if (read <= 0) break
                count += read
            }
            return PublishDirectory.Contents(before, buffer.copyOf(count), system { describe(Os.fstat(descriptor)) })
        } finally {
            runCatching { Os.close(descriptor) }
        }
    }

    override fun close() = holder.close()

    private fun child(name: String): String {
        if (name.isEmpty() || name == "." || name == ".." || '/' in name || '\u0000' in name) throw IOException("Not a name: $name")
        return "$base/$name"
    }

    companion object {
        // Not in OsConstants before API 27; the value is the same on every Android architecture.
        private val CLOSE_ON_EXEC = if (Build.VERSION.SDK_INT >= 27) OsConstants.O_CLOEXEC else 0x80000

        /** [path] opened as the top of a tree, or null when it is not a directory or is a link. */
        fun open(path: String): PublishDirectory? = descriptor(path)?.let(::adopt)

        /**
         * Never waits (a pipe with no writer would otherwise hang the command) and never follows
         * a link in the last step. Null for a link; any other failure is an [IOException].
         */
        private fun descriptor(path: String): FileDescriptor? = try {
            Os.open(path, OsConstants.O_RDONLY or OsConstants.O_NONBLOCK or OsConstants.O_NOFOLLOW or CLOSE_ON_EXEC, 0)
        } catch (e: ErrnoException) {
            if (e.errno == OsConstants.ELOOP) null else throw IOException(e)
        }

        /** Keeps [descriptor] as a directory, or closes it and answers null when it is not one. */
        private fun adopt(descriptor: FileDescriptor): PublishDirectory? {
            try {
                if (system { describe(Os.fstat(descriptor)) }.kind != PublishDirectory.Kind.DIRECTORY) return null
                // The copy has a number that can be written into a /proc path; the original cannot say its own.
                return DescriptorPublishDirectory(ParcelFileDescriptor.dup(descriptor))
            } finally {
                runCatching { Os.close(descriptor) }
            }
        }

        private fun describe(stat: android.system.StructStat): PublishDirectory.Stat {
            val kind = when {
                OsConstants.S_ISREG(stat.st_mode) -> PublishDirectory.Kind.FILE
                OsConstants.S_ISDIR(stat.st_mode) -> PublishDirectory.Kind.DIRECTORY
                OsConstants.S_ISLNK(stat.st_mode) -> PublishDirectory.Kind.LINK
                else -> PublishDirectory.Kind.OTHER
            }
            val modified = if (Build.VERSION.SDK_INT >= 27) stat.st_mtim.tv_sec * 1_000_000_000L + stat.st_mtim.tv_nsec
                else stat.st_mtime * 1_000_000_000L
            return PublishDirectory.Stat(kind, stat.st_size, modified)
        }

        private inline fun <T> system(call: () -> T): T = try { call() } catch (e: ErrnoException) { throw IOException(e) }
    }
}
