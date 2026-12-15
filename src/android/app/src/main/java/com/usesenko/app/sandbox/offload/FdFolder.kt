package com.usesenko.app.sandbox.offload

import android.os.ParcelFileDescriptor
import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import com.usesenko.app.office.core.DocsFolder
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileDescriptor
import java.io.IOException
import java.nio.file.FileAlreadyExistsException

/**
 * A [DocsFolder] pinned by a directory descriptor (review N1, N4). The folder is opened once
 * (`O_NOFOLLOW`, checked to be a directory), and the opened descriptor must name the expected folder
 * (`readlink /proc/self/fd/D`). Every later step goes through `/proc/self/fd/D/<name>`, which the
 * kernel resolves from the opened directory, never from the folder's path again:
 * - creating a file (`O_CREAT | O_EXCL | O_NOFOLLOW`, then fsync);
 * - reading one (`O_NOFOLLOW | O_NONBLOCK`, regular files only);
 * - listing, deleting and renaming.
 *
 * A link swapped in for the folder or a parent after it was opened is therefore never followed,
 * and neither is a link at an entry.
 */
class FdFolder private constructor(private val descriptor: ParcelFileDescriptor, override val path: File) : DocsFolder {
    private val base = "/proc/self/fd/${descriptor.fd}"

    private fun at(name: String): String {
        require(name.isNotEmpty() && '/' in name == false && name != "." && name != "..") { "bad name" }
        return "$base/$name"
    }

    override fun list(): List<String> = File(base).list()?.toList() ?: throw IOException("Can't list $path")

    override fun kind(name: String): DocsFolder.Kind? = try {
        val mode = Os.lstat(at(name)).st_mode
        when {
            OsConstants.S_ISLNK(mode) -> DocsFolder.Kind.LINK
            OsConstants.S_ISREG(mode) -> DocsFolder.Kind.FILE
            OsConstants.S_ISDIR(mode) -> DocsFolder.Kind.DIRECTORY
            else -> DocsFolder.Kind.OTHER
        }
    } catch (e: ErrnoException) {
        if (e.errno == OsConstants.ENOENT) null else throw IOException(e)
    }

    override fun linkTarget(name: String): File? = try {
        // Resolved from the pinned folder: a relative link is relative to it.
        File(at(name)).canonicalFile
    } catch (e: IOException) {
        null
    }

    override fun read(name: String, limit: Long): ByteArray {
        val fd = try {
            Os.open(at(name), OsConstants.O_RDONLY or OsConstants.O_NOFOLLOW or OsConstants.O_NONBLOCK or OsCompat.oCloexec, 0)
        } catch (e: ErrnoException) {
            throw IOException(e)
        }
        try {
            val stat = try { Os.fstat(fd) } catch (e: ErrnoException) { throw IOException(e) }
            if (!OsConstants.S_ISREG(stat.st_mode)) throw IOException("$name is not a file")
            if (stat.st_size > limit) throw com.usesenko.app.office.core.TooLargeException(name)
            return readAll(fd, limit)
        } finally {
            Os.close(fd)
        }
    }

    /**
     * [name] opened for reading without waiting (`O_NONBLOCK`, so a FIFO cannot stall the open) and
     * without following a link, kept only when the open descriptor is a regular file. The caller
     * closes it; null otherwise.
     */
    fun openRegular(name: String): ParcelFileDescriptor? {
        val fd = try {
            Os.open(at(name), OsConstants.O_RDONLY or OsConstants.O_NOFOLLOW or OsConstants.O_NONBLOCK or OsCompat.oCloexec, 0)
        } catch (e: ErrnoException) {
            return null
        }
        // adopt closes fd whatever happens; a failed copy (EMFILE) is no file.
        val held = try { adopt(fd) } catch (e: IOException) { return null }
        val regular = try { OsConstants.S_ISREG(Os.fstat(held.fileDescriptor).st_mode) } catch (e: ErrnoException) { false }
        if (!regular) {
            held.close()
            return null
        }
        return held
    }

    override fun create(name: String, bytes: ByteArray) {
        val flags = OsConstants.O_WRONLY or OsConstants.O_CREAT or OsConstants.O_EXCL or OsConstants.O_NOFOLLOW or OsCompat.oCloexec
        val fd = try {
            Os.open(at(name), flags, 0x180) // 0600
        } catch (e: ErrnoException) {
            if (e.errno == OsConstants.EEXIST) throw FileAlreadyExistsException(name)
            throw IOException(e)
        }
        var written = false
        try {
            var offset = 0
            while (offset < bytes.size) offset += Os.write(fd, bytes, offset, bytes.size - offset)
            Os.fsync(fd)
            written = true
        } catch (e: ErrnoException) {
            throw IOException(e)
        } finally {
            Os.close(fd)
            if (!written) runCatching { Os.remove(at(name)) }
        }
    }

    override fun input(name: String): java.io.InputStream =
        openRegular(name)?.let { ParcelFileDescriptor.AutoCloseInputStream(it) } ?: throw IOException("$name is not a file")

    override fun create(name: String, source: java.io.InputStream, limit: Long) {
        val flags = OsConstants.O_WRONLY or OsConstants.O_CREAT or OsConstants.O_EXCL or OsConstants.O_NOFOLLOW or OsCompat.oCloexec
        val fd = try {
            Os.open(at(name), flags, 0x180) // 0600
        } catch (e: ErrnoException) {
            if (e.errno == OsConstants.EEXIST) throw FileAlreadyExistsException(name)
            throw IOException(e)
        }
        var written = false
        try {
            com.usesenko.app.office.core.copyCounted(source, limit, name) { chunk, count ->
                var offset = 0
                while (offset < count) offset += Os.write(fd, chunk, offset, count - offset)
            }
            Os.fsync(fd)
            written = true
        } catch (e: ErrnoException) {
            throw IOException(e)
        } finally {
            Os.close(fd)
            if (!written) runCatching { Os.remove(at(name)) }
        }
    }

    override fun delete(name: String) = try {
        Os.remove(at(name))
    } catch (e: ErrnoException) {
        throw IOException(e)
    }

    override fun rename(from: String, to: String) = try {
        Os.rename(at(from), at(to))
    } catch (e: ErrnoException) {
        throw IOException(e)
    }

    override fun close() = descriptor.close()

    companion object {
        /**
         * Whether descriptors can be used: on the device (ART), not on a desktop JVM, where `android.system.Os`
         * is a stub that does nothing. Callers fall back to a path-based folder there (JVM tests).
         */
        val available: Boolean = System.getProperty("java.vm.name") == "Dalvik"

        /** The real path of an open descriptor. */
        fun realPath(fd: Int): File? = try {
            File(Os.readlink("/proc/self/fd/$fd"))
        } catch (e: ErrnoException) {
            null
        }

        /**
         * Opens [expected] (a resolved path) when the opened directory really is there: not a link,
         * and its descriptor names [expected]. Null otherwise. [allowed] checks the real path too.
         */
        fun open(expected: File, allowed: (File) -> Boolean = { true }): FdFolder? {
            // (OsConstants has no O_DIRECTORY, whose value differs by architecture: fstat says it is one.)
            val fd = try {
                Os.open(expected.path, OsConstants.O_RDONLY or OsConstants.O_NOFOLLOW or OsConstants.O_NONBLOCK or OsCompat.oCloexec, 0)
            } catch (e: ErrnoException) {
                return null
            }
            val descriptor = try { adopt(fd) } catch (e: IOException) { return null }
            val directory = try {
                OsConstants.S_ISDIR(Os.fstat(descriptor.fileDescriptor).st_mode)
            } catch (e: ErrnoException) {
                false
            }
            val real = realPath(descriptor.fd)
            if (!directory || real != expected.absoluteFile || !allowed(real)) {
                descriptor.close()
                return null
            }
            return FdFolder(descriptor, real)
        }

        /**
         * Opens [relative] below [base] (a resolved app folder the guest can't change), one name at
         * a time: each through its parent's descriptor (`/proc/self/fd/P/<name>`, `O_NOFOLLOW`, a
         * directory), created there when missing and [create] is set (mkdir through the parent's
         * descriptor, never a path walk). A link anywhere on the way refuses it: null, and nothing
         * is created past it. Review N5.
         */
        fun openBelow(base: File, relative: String, create: Boolean): FdFolder? {
            val names = relative.split('/').filter { it.isNotEmpty() }
            if (names.any { it == "." || it == ".." }) return null
            var current = open(base) ?: return null
            for (name in names) {
                val at = "/proc/self/fd/${current.descriptor.fd}/$name"
                try {
                    if (create) {
                        try {
                            Os.mkdir(at, 0x1C0) // 0700; fails on anything already there, a link included
                        } catch (e: ErrnoException) {
                            if (e.errno != OsConstants.EEXIST) throw e
                        }
                    }
                    val fd = Os.open(at, OsConstants.O_RDONLY or OsConstants.O_NOFOLLOW or OsConstants.O_NONBLOCK or OsCompat.oCloexec, 0)
                    val next = try {
                        adopt(fd)
                    } catch (e: IOException) {
                        current.close()
                        return null
                    }
                    val directory = try {
                        OsConstants.S_ISDIR(Os.fstat(next.fileDescriptor).st_mode)
                    } catch (e: ErrnoException) {
                        false
                    }
                    if (!directory) {
                        next.close()
                        current.close()
                        return null
                    }
                    val real = realPath(next.fd)
                    current.close()
                    current = FdFolder(next, real ?: File("/proc/unknown"))
                } catch (e: ErrnoException) {
                    current.close()
                    return null
                }
            }
            // The whole way down was real directories: the folder is where it is meant to be.
            if (current.path != File(base, names.joinToString("/"))) {
                current.close()
                return null
            }
            return current
        }

        /** A ParcelFileDescriptor owning [fd] (a duplicate, so its number is known); [fd] is closed. */
        fun adopt(fd: FileDescriptor): ParcelFileDescriptor = try {
            ParcelFileDescriptor.dup(fd)
        } finally {
            Os.close(fd)
        }

        fun readAll(fd: FileDescriptor, limit: Long): ByteArray {
            val out = ByteArrayOutputStream()
            val chunk = ByteArray(64 * 1024)
            while (true) {
                val n = try {
                    Os.read(fd, chunk, 0, chunk.size)
                } catch (e: ErrnoException) {
                    throw IOException(e)
                }
                if (n <= 0) break
                out.write(chunk, 0, n)
                if (out.size() > limit) throw IOException("too large")
            }
            return out.toByteArray()
        }
    }
}
