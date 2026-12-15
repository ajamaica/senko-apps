package com.usesenko.app.backup

import java.io.ByteArrayOutputStream
import java.io.File
import java.io.InputStream
import java.util.zip.ZipEntry
import java.util.zip.ZipInputStream

internal const val BACKUP_ZIP_BUFFER_BYTES = 256 * 1024

internal object BackupZipReader {
    // Forward scans also recover local entries when the central directory is damaged.
    private inline fun scan(file: File, visit: (ZipEntry, ZipInputStream) -> Boolean) {
        ZipInputStream(file.inputStream().buffered()).use { input ->
            while (true) {
                val entry = input.nextEntry ?: break
                if (!visit(entry, input)) break
                input.closeEntry()
            }
        }
    }

    fun names(file: File): List<String> = buildList {
        BackupZipReader.scan(file) { entry, _ -> add(entry.name); true }
    }

    fun read(file: File, name: String, maxBytes: Int): ByteArray? {
        var result: ByteArray? = null
        scan(file) { entry, input ->
            if (entry.name != name && !entry.name.endsWith("/$name")) true
            else {
                val buffer = ByteArray(minOf(maxBytes, 64 * 1024))
                val output = ByteArrayOutputStream()
                var remaining = maxBytes
                while (remaining > 0) {
                    val count = input.readBackupPrefix(buffer, minOf(buffer.size, remaining))
                    if (count == 0) break
                    output.write(buffer, 0, count)
                    remaining -= count
                }
                result = output.toByteArray()
                false
            }
        }
        return result
    }

    /**
     * Unpacks [file] under [destination]. A package of more than [maxEntries] entries, or one that
     * unpacks to more than [maxBytes] in all (counted as written, whatever its headers declare), is
     * refused partway; the caller deletes what was written.
     */
    fun extract(
        file: File,
        destination: File,
        progress: ((String) -> Unit)?,
        maxEntries: Int = BackupRestoreLimits.MAX_ENTRIES,
        maxBytes: Long = BackupRestoreLimits.extractionBudget(destination.apply { mkdirs() }),
    ) {
        destination.mkdirs()
        val paths = ExtractionPaths(destination.canonicalFile)
        val buffer = ByteArray(BACKUP_ZIP_BUFFER_BYTES)
        var entries = 0
        var written = 0L
        scan(file) { entry, input ->
            BackupZipWriter.checkEntryCount(++entries, maxEntries)
            val target = paths.resolve(entry.name)
            if (entry.isDirectory) target.mkdirs()
            else {
                target.parentFile?.mkdirs()
                target.outputStream().buffered().use { output ->
                    // The budget is the device's free space less the reserve: going over it is running out of room.
                    try {
                        copyBackupBytes(input, buffer, maxBytes - written) { bytes, count -> output.write(bytes, 0, count); written += count }
                    } catch (_: BackupZip.ZipException) { throw BackupRestoreLimits.NotEnoughSpaceException() }
                }
                progress?.invoke(entry.name)
            }
            true
        }
    }

    private class ExtractionPaths(private val root: File) {
        private val prefix = root.path + File.separator

        fun resolve(name: String): File {
            fun reject(): Nothing = throw BackupZip.ZipException("Refusing unsafe entry path: $name")
            if (name.startsWith('/') || name.startsWith('\\')) reject()
            val parts = name.split('/', '\\').filter(String::isNotEmpty)
            if (".." in parts) reject()
            val target = File(root, parts.joinToString(File.separator))
            val canonical = target.canonicalPath
            if (canonical != root.path && !canonical.startsWith(prefix)) reject()
            return target
        }
    }
}

internal fun InputStream.readBackupPrefix(buffer: ByteArray, limit: Int): Int {
    var used = 0
    while (used < limit) {
        val count = read(buffer, used, limit - used)
        if (count < 0) break
        if (count == 0) {
            val byte = read()
            if (byte < 0) break
            buffer[used++] = byte.toByte()
        } else used += count
    }
    return used
}

internal inline fun copyBackupBytes(
    input: InputStream,
    buffer: ByteArray,
    limit: Long = Long.MAX_VALUE,
    consume: (ByteArray, Int) -> Unit,
) {
    var total = 0L
    while (true) {
        var count = input.read(buffer)
        if (count < 0) return
        if (count == 0) {
            val byte = input.read()
            if (byte < 0) return
            buffer[0] = byte.toByte()
            count = 1
        }
        if (count.toLong() > limit - total) {
            throw BackupZip.ZipException("Package member exceeds its $limit-byte size limit.")
        }
        consume(buffer, count)
        total += count
    }
}
