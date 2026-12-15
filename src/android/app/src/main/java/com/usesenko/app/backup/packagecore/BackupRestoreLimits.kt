package com.usesenko.app.backup

import java.io.ByteArrayOutputStream
import java.io.File
import java.io.InputStream

/**
 * Bounds on what restoring a package may read into memory or unpack onto disk. A package can come
 * from anywhere, so none of its sizes is trusted: every read is limited by the bytes actually read.
 */
internal object BackupRestoreLimits {
    /**
     * The largest `manifest.json` read. Its integrity map holds one line per member (an encrypted
     * blob's is about 150 bytes), so a writer's 65,534 members need about 10 MB. iOS peeks at the
     * manifest with the same limit.
     */
    const val MAX_MANIFEST_BYTES = 16 * 1024 * 1024

    /** `manifest.mac` holds one hex MAC. */
    const val MAX_MAC_BYTES = 64 * 1024

    /**
     * Each member a package carries needs a 64-character hash in a manifest of at most
     * [MAX_MANIFEST_BYTES], so no valid package has more members than this.
     */
    const val MAX_ENTRIES = MAX_MANIFEST_BYTES / 64

    /**
     * The JSON documents of a package (provider settings, environment variables, MCP servers,
     * credentials) and each memory file. The app's own readers of the files these become stop at
     * the same size (`GuestFolderFiles.READ_LIMIT`).
     */
    const val MAX_DOCUMENT_BYTES = 16 * 1024 * 1024

    /**
     * One record of a `.jsonl` shard. While a record is restored it is held about five times over (its bytes, its
     * text, the parsed tree, the parts re-encoded for the database, the database's bound copy): about 100 MB at
     * this size, one record at a time, within the app's large heap. The writer has no cap of its own; a record
     * over this is counted as unreadable, never dropped silently.
     */
    const val MAX_RECORD_BYTES = 16 * 1024 * 1024

    /** How deeply a package's JSON may nest: the parser recurses, and nothing a writer makes nests past a dozen. */
    const val MAX_JSON_DEPTH = 64

    /** Whether [text]'s brackets nest at most [limit] deep, counted outside strings. Linear, no allocation. */
    fun nestingWithin(text: String, limit: Int = MAX_JSON_DEPTH): Boolean {
        var depth = 0
        var inString = false
        var escaped = false
        for (char in text) {
            if (inString) {
                when {
                    escaped -> escaped = false
                    char == '\\' -> escaped = true
                    char == '"' -> inString = false
                }
                continue
            }
            when (char) {
                '"' -> inString = true
                '[', '{' -> if (++depth > limit) return false
                // Clamped at zero: closing brackets first must not buy room for deeper nesting later.
                ']', '}' -> if (depth > 0) depth--
            }
        }
        return true
    }

    /** [text] when it may be parsed ([nestingWithin]), else null. */
    fun parsable(text: String): String? = text.takeIf { nestingWithin(it) }

    /** Unpacking never leaves less free space than this on the device. */
    const val FREE_SPACE_RESERVE_BYTES = 512L * 1024 * 1024

    /** How many bytes a package may unpack to under [folder]: its free space less the reserve. */
    fun extractionBudget(folder: File, usable: Long = usableSpace(folder)): Long =
        (usable - FREE_SPACE_RESERVE_BYTES).coerceAtLeast(0)

    /** Free space of the volume [folder] is on, read at its nearest existing folder (a missing one reads as 0). */
    private fun usableSpace(folder: File): Long =
        generateSequence(folder.absoluteFile) { it.parentFile }.firstOrNull { it.exists() }?.usableSpace ?: 0

    /** The device would fall under the free-space reserve. The restore page shows it in the user's language. */
    class NotEnoughSpaceException : BackupZip.ZipException("Not enough free space to restore this backup.")

    /** Throws [NotEnoughSpaceException] when writing [bytes] more under [folder] would leave less than the reserve free. */
    fun ensureSpace(folder: File, bytes: Long, free: (File) -> Long = ::extractionBudget) {
        if (bytes > free(folder)) throw NotEnoughSpaceException()
    }

    /**
     * Removes the folders a restore makes in [cacheDir] (the unpacked package, `restore-*`, and the decrypted
     * members, `backup-import-*`), so a restore that never finished leaves no decrypted secret behind. Never
     * follows a link. Returns how many were removed.
     */
    fun sweepRestoreFolders(cacheDir: File): Int = cacheDir.listFiles().orEmpty()
        .filter { (it.name.startsWith("restore-") || it.name.startsWith("backup-import-")) && java.nio.file.Files.isDirectory(it.toPath(), java.nio.file.LinkOption.NOFOLLOW_LINKS) }
        .count { com.usesenko.app.sandbox.GuestFolderFiles.deleteTree(it) }

    /** The whole of [file], or null when it is missing or longer than [limit] bytes. */
    fun readBounded(file: File, limit: Int): ByteArray? {
        if (!file.isFile) return null
        return file.inputStream().use { input -> readAtMost(input, limit) }
    }

    /** At most [limit] bytes of [input]; null when there are more. */
    fun readAtMost(input: InputStream, limit: Int): ByteArray? {
        val output = ByteArrayOutputStream(minOf(limit, 64 * 1024) + 1)
        val buffer = ByteArray(64 * 1024)
        var total = 0L
        while (true) {
            val count = input.read(buffer)
            if (count < 0) return output.toByteArray()
            total += count
            if (total > limit) return null
            output.write(buffer, 0, count)
        }
    }

    /**
     * The lines of [file] (UTF-8, split at `\n`, a trailing `\r` dropped). A line longer than [maxLineBytes] comes
     * back as null, and only that many of its bytes are ever held. Read to its end, it closes the file; a caller
     * that may stop early uses [LineReader] instead.
     */
    fun lines(file: File, maxLineBytes: Int = MAX_RECORD_BYTES): Sequence<String?> = LineReader(listOf(file), maxLineBytes).lines

    /**
     * The lines of [files], one after another, as [lines] reads them. [close] closes the file being read, so a
     * reader abandoned partway (an error, a full disk) does not keep it open.
     */
    class LineReader(
        private val files: List<File>,
        private val maxLineBytes: Int = MAX_RECORD_BYTES,
        private val open: (File) -> InputStream = { it.inputStream() },
    ) : java.io.Closeable {
        @Volatile private var current: InputStream? = null

        val lines: Sequence<String?> = sequence {
            for (file in files) {
                val input = open(file)
                current = input
                try { yieldAll(linesOf(input)) } finally { input.close(); current = null }
            }
        }

        override fun close() { current?.close(); current = null }

        private fun linesOf(input: InputStream): Sequence<String?> = sequence {
            val buffer = ByteArray(64 * 1024)
            val line = ByteArrayOutputStream()
            var tooLong = false
            var pending = false
            fun take(from: Int, until: Int) {
                if (from == until) return
                pending = true
                if (tooLong) return
                if (until - from > maxLineBytes - line.size()) { tooLong = true; line.reset() } else line.write(buffer, from, until - from)
            }
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                var start = 0
                for (index in 0 until count) {
                    if (buffer[index] != '\n'.code.toByte()) continue
                    take(start, index)
                    yield(if (tooLong) null else line.toString(Charsets.UTF_8.name()).removeSuffix("\r"))
                    line.reset(); tooLong = false; pending = false
                    start = index + 1
                }
                take(start, count)
            }
            if (pending) yield(if (tooLong) null else line.toString(Charsets.UTF_8.name()).removeSuffix("\r"))
        }
    }
}
