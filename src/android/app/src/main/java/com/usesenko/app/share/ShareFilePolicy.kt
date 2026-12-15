package com.usesenko.app.share

import android.content.Context
import android.os.Build
import android.os.ParcelFileDescriptor
import android.system.Os
import android.system.OsConstants
import java.io.File
import java.nio.file.Path
import java.nio.file.Paths

/**
 * Which file a `file://` share or "Open with" from another app may make Senko read. Senko reads such a file with its
 * own access, so a caller could otherwise name Senko's private storage (its databases, settings and sandbox), or an
 * open descriptor through /proc, and have it copied into a chat's attachments. Content URIs to Senko's own providers
 * are refused by `SheetsOpenActivity.isOwnProvider`.
 */
internal object ShareFilePolicy {
    /** O_CLOEXEC on Linux (octal 02000000), the same on every Android ABI. */
    private const val LINUX_O_CLOEXEC = 0x80000

    /** Kernel file systems: /proc/self/fd/N names any open descriptor (a deleted file, a memfd). */
    private val kernelRoots: List<Path> = listOf("/proc", "/sys", "/dev").map { Paths.get(it) }

    /**
     * The file [path] names with every link resolved, or null when it is not an existing absolute regular file, lies
     * inside one of [privateRoots] or a kernel file system, or cannot be resolved exactly (no fallback to a parent).
     */
    fun readable(path: String?, privateRoots: List<File>): File? {
        if (path.isNullOrEmpty() || !path.startsWith("/")) return null
        val given = runCatching { Paths.get(path).normalize() }.getOrNull() ?: return null
        if (kernelRoots.any { given.startsWith(it) }) return null
        // toRealPath fails for a name that does not resolve, where File.canonicalFile would fall back to a parent.
        val real = runCatching { given.toRealPath() }.getOrNull() ?: return null
        if (kernelRoots.any { real.startsWith(it) }) return null
        val file = real.toFile()
        if (!file.isFile || inside(real, privateRoots)) return null
        return file
    }

    /** Whether the descriptor opened for [checked] is that file: [opened] is what the kernel says it holds. */
    fun openedIsChecked(checked: File, opened: String?, privateRoots: List<File>): Boolean {
        if (opened == null || opened != checked.path) return false
        val path = runCatching { Paths.get(opened) }.getOrNull() ?: return false
        return kernelRoots.none { path.startsWith(it) } && !inside(path, privateRoots)
    }

    /**
     * Opens the file [path] names for reading, or null when [readable] refuses it or the descriptor that opened is not
     * the file that was checked (a link swapped in between). Read from the returned descriptor, never from [path].
     */
    fun open(path: String?, privateRoots: List<File>): ParcelFileDescriptor? =
        readable(path, privateRoots)?.let { openVerified(it, privateRoots) }

    /**
     * Opens [file] without blocking (a FIFO swapped in returns at once instead of waiting for a writer), without
     * following a final link and closed on exec, then keeps it only if fstat says it is a regular file and the kernel
     * says the descriptor holds [file] itself.
     */
    internal fun openVerified(file: File, privateRoots: List<File>): ParcelFileDescriptor? {
        // OsConstants.O_CLOEXEC only exists from API 27; on Android 8.0 reading it would crash, so use Linux's value.
        val closeOnExec = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) OsConstants.O_CLOEXEC else LINUX_O_CLOEXEC
        val flags = OsConstants.O_RDONLY or OsConstants.O_NONBLOCK or OsConstants.O_NOFOLLOW or closeOnExec
        val raw = runCatching { Os.open(file.path, flags, 0) }.getOrNull() ?: return null
        val descriptor = try {
            if (!OsConstants.S_ISREG(Os.fstat(raw).st_mode)) return null
            ParcelFileDescriptor.dup(raw)
        } catch (_: Exception) {
            return null
        } finally {
            runCatching { Os.close(raw) }
        }
        val opened = runCatching { Os.readlink("/proc/self/fd/${descriptor.fd}") }.getOrNull()
        if (!openedIsChecked(file, opened, privateRoots)) {
            runCatching { descriptor.close() }
            return null
        }
        return descriptor
    }

    private fun inside(path: Path, privateRoots: List<File>): Boolean = privateRoots.any { root ->
        val resolved = runCatching { root.toPath().toRealPath() }.getOrElse { runCatching { root.canonicalFile.toPath() }.getOrNull() }
            ?: return@any true
        path.startsWith(resolved)
    }

    /**
     * Senko's own storage: credential- and device-protected data, and its folders on every shared-storage volume
     * (Android/data, Android/media and Android/obb).
     */
    @Suppress("DEPRECATION")
    fun privateRoots(context: Context): List<File> = (listOfNotNull(
        context.dataDir,
        context.filesDir.parentFile,
        context.createDeviceProtectedStorageContext().dataDir,
        context.getExternalFilesDir(null)?.parentFile,
        context.externalCacheDir?.parentFile,
        context.obbDir,
    ) + context.getExternalFilesDirs(null).filterNotNull().mapNotNull { it.parentFile } +
        context.externalMediaDirs.filterNotNull() + context.obbDirs.filterNotNull()).distinct()
}
