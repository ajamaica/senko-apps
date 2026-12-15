package com.usesenko.app.office

import androidx.annotation.VisibleForTesting
import com.usesenko.app.office.core.DocsCommand
import java.io.File
import java.io.FileInputStream
import java.io.InputStream
import java.nio.ByteBuffer
import java.nio.charset.CodingErrorAction
import java.nio.file.Files

/**
 * The host files behind the guest paths `senko-docs` takes (`--ops`, `--markdown`,
 * `--from-markdown`, `--out`; SPEC.md "Agent tool and Draft with Senko" B.2, B.7). The
 * guest's argv reaches the handler untranslated (the Rust runtime passes the native command's
 * arguments as the guest wrote them), so every path is a guest path:
 * - it is normalized ([DocsCommand.normalizedGuestPath]);
 * - it is mapped only through the guest's own mounts ([Layout]);
 * - it is refused when its real location (links resolved) leaves those mounts.
 *
 * Only the resolved (canonical) file is used after that check. Reads verify the descriptor
 * they actually opened, and writes check their folder again just before the file moves in
 * (DocsCommand). That way a link the guest swaps in between the check and the use can't
 * reach anything outside the mounts. There is no host-path passthrough: a host path typed
 * by the guest lands in the root filesystem. iOS mirror: DocsOffloadBridge.hostPath(forGuest:sessionId:).
 */
object DocsGuestPaths {
    const val MAX_INPUT_BYTES = 1 shl 20

    /**
     * What one guest can reach. [lookup] maps a normalized absolute guest path through the
     * mounts. [roots] are the host folders those mounts reach. [lockedRoots] are the host
     * folders of read-only (locked) user mounts. [lockedGuest] tells whether a normalized
     * guest path names a locked mount.
     */
    class Layout(
        val lookup: (String) -> File?,
        val roots: List<File>,
        val lockedRoots: List<File> = emptyList(),
        val lockedGuest: (String) -> Boolean = { false },
    ) {
        /** Runtime staging may need write access separately from an input lookup. */
        internal var nativeOutput: ((String) -> File?)? = null
    }

    /** Called between the containment check and the use (tests swap a link here). */
    @VisibleForTesting
    @Volatile
    var afterCheck: ((File) -> Unit)? = null

    /** [path]'s resolved host file, or null for a relative path or one whose real location is outside every root. */
    fun hostFile(path: String, layout: Layout): File? {
        if (!path.startsWith("/")) return null
        val file = layout.lookup(DocsCommand.normalizedGuestPath(path)) ?: return null
        val real = canonical(file) ?: return null
        return real.takeIf { inside(it, layout.roots) }
    }

    /**
     * An `--out` path's host file: its folder resolved (inside the mounts), with the final name as
     * given, so a link at that name is replaced by the write, never followed (review N6). Null
     * when the folder doesn't resolve inside the mounts. A path in a locked mount, by its name or
     * once its folder is resolved, is refused with [DocsCommand.Refused], which the command
     * reports with its locked-folder message (as FileWriteTool refuses it). The core checks the
     * name itself first ([DocsEnvironment.isLocked]).
     */
    fun outputFile(path: String, layout: Layout): File? {
        if (!path.startsWith("/")) return null
        val normalized = DocsCommand.normalizedGuestPath(path)
        if (layout.lockedGuest(normalized)) throw DocsCommand.Refused("locked: $path")
        layout.nativeOutput?.let { resolve ->
            val output = resolve(normalized) ?: return null
            val folder = output.parentFile?.let(::canonical) ?: return null
            if (!inside(folder, layout.roots)) return null
            if (inside(folder, layout.lockedRoots)) throw DocsCommand.Refused("locked: $path")
            return File(folder, output.name)
        }
        val name = normalized.substringAfterLast('/')
        if (name.isEmpty()) return null
        val folder = hostFile(normalized.substringBeforeLast('/').ifEmpty { "/" }, layout) ?: return null
        val file = File(folder, name)
        if (inside(file, layout.lockedRoots)) throw DocsCommand.Refused("locked: $path")
        return file
    }

    /** An opened file and the real path of what was opened (null when the platform can't tell). */
    class Opened(val stream: InputStream, val real: File?)

    /** Opens a file for reading; the JVM default can't name the opened descriptor. */
    val plainOpener: (File) -> Opened = { Opened(FileInputStream(it), null) }

    /**
     * The UTF-8 text of [file] (from [hostFile]), a regular file of at most [MAX_INPUT_BYTES],
     * else null (B.2). The descriptor actually opened must still be inside [roots]. Where
     * [opener] can't name it, the path is resolved again after opening.
     */
    fun readInput(file: File?, roots: List<File>, opener: (File) -> Opened = plainOpener): String? {
        if (file == null || !Files.isRegularFile(file.toPath())) return null
        afterCheck?.invoke(file)
        return try {
            val opened = opener(file)
            opened.stream.use { input ->
                val real = opened.real ?: canonical(file) ?: return null
                if (!inside(real, roots) || !real.isFile) return null
                // A bounded read (minSdk 26 has no readNBytes): one byte past the limit is enough to refuse.
                val buffer = java.io.ByteArrayOutputStream()
                val chunk = ByteArray(64 * 1024)
                while (buffer.size() <= MAX_INPUT_BYTES) {
                    val read = input.read(chunk, 0, minOf(chunk.size, MAX_INPUT_BYTES + 1 - buffer.size()))
                    if (read < 0) break
                    buffer.write(chunk, 0, read)
                }
                if (buffer.size() > MAX_INPUT_BYTES) return null
                Charsets.UTF_8.newDecoder()
                    .onMalformedInput(CodingErrorAction.REPORT).onUnmappableCharacter(CodingErrorAction.REPORT)
                    .decode(ByteBuffer.wrap(buffer.toByteArray())).toString()
            }
        } catch (e: Exception) {
            null
        }
    }

    /**
     * Whether [file] (already resolved) is one of [roots] or inside one. Roots are taken as given
     * (the caller builds them from resolved app paths): resolving one here would follow a link
     * planted in its place.
     */
    fun inside(file: File, roots: List<File>): Boolean = roots.any { root ->
        val base = root.absoluteFile
        file == base || file.path.startsWith(base.path + File.separator)
    }

    private fun canonical(file: File): File? = try {
        file.canonicalFile
    } catch (e: Exception) {
        null
    }
}
