package com.usesenko.app.backup

import com.usesenko.app.logging.AppLogger
import java.io.File
import java.io.InputStream
import java.nio.file.Files
import java.nio.file.LinkOption
import java.nio.file.StandardOpenOption
import java.security.MessageDigest

/** Content-addressed, first-seen metadata for a single backup staging directory. */
class BackupBlobStore(stagingRoot: File, private val maxFileBytes: Long?) {
    private val blobs = File(stagingRoot, "blobs")
    private val entries = linkedMapOf<String, BackupBlobIndexEntry>()
    private val skipped = mutableListOf<SkippedPath>()
    val maxFileBytesForManifest: Long? get() = maxFileBytes
    val blobIndex: List<BackupBlobIndexEntry> get() = entries.values.toList()
    var totalBytesStored = 0L
        private set
    var skippedFiles = 0
        private set
    var skippedBytes = 0L
        private set
    val skippedPaths: List<SkippedPath> get() = skipped.toList()
    data class SkippedPath(val path: String, val size: Long)
    sealed interface Outcome {
        data class Stored(val sha256: String, val size: Long) : Outcome
        data class Duplicate(val sha256: String, val size: Long) : Outcome
        data class SkippedTooLarge(val size: Long) : Outcome
    }
    private fun member(hash: String) = File(File(blobs, hash.take(2)), hash)
    fun rehydrateFromFileIndex(fileIndex: File) {
        if (!fileIndex.isFile) return
        var recovered = 0
        fileIndex.useLines { lines -> lines.forEach { line ->
            val entry = runCatching { BackupFormat.json.decodeFromString(BackupFileIndexEntry.serializer(), line) }.getOrNull() ?: return@forEach
            val hash = entry.sha256 ?: return@forEach
            if (entry.skipped != null || entry.isDirectory == true || hash in entries || !member(hash).isFile || !member(hash).canonicalPath.startsWith(blobs.canonicalPath + File.separator)) return@forEach
            entries[hash] = BackupBlobIndexEntry(hash, entry.size, entry.path, mime = mimeType(entry.path))
            totalBytesStored += entry.size
            recovered++
        } }
        if (recovered > 0) AppLogger.info("Backup", "[Backup] resume: recovered $recovered blob(s) from a previous attempt")
    }
    /** [file] is read twice, each time without following a link at its name: a link swapped in between fails the read. */
    fun addFile(file: File, logicalPath: String, sessionId: String? = null): Outcome {
        val size = file.length()
        if (maxFileBytes != null && size > maxFileBytes) {
            skippedFiles++; skippedBytes += size; skipped += SkippedPath(logicalPath, size)
            AppLogger.info("Backup", "[Backup] skip (size cap) $logicalPath size=$size > $maxFileBytes")
            return Outcome.SkippedTooLarge(size)
        }
        val hash = noFollowInput(file).use(::sha256)
        if (hash in entries) return Outcome.Duplicate(hash, size)
        val destination = member(hash)
        destination.parentFile?.mkdirs()
        noFollowInput(file).use { input -> destination.outputStream().use { input.copyTo(it) } }
        entries[hash] = BackupBlobIndexEntry(hash, size, logicalPath, sessionId, mimeType(logicalPath))
        totalBytesStored += size
        return Outcome.Stored(hash, size)
    }
    companion object {
        fun sha256(input: InputStream): String {
            val digest = MessageDigest.getInstance("SHA-256")
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                if (count == 0) {
                    val byte = input.read()
                    if (byte < 0) break
                    digest.update(byte.toByte())
                } else digest.update(buffer, 0, count)
            }
            return digest.digest().joinToString("") { "%02x".format(it) }
        }
        fun sha256OfFile(file: File): String = file.inputStream().use(::sha256)
        private fun noFollowInput(file: File): InputStream = Files.newInputStream(file.toPath(), StandardOpenOption.READ, LinkOption.NOFOLLOW_LINKS)
        fun mimeType(path: String): String? = when (path.substringAfterLast('.', "").lowercase(java.util.Locale.ROOT)) {
            "png" -> "image/png"; "jpg", "jpeg" -> "image/jpeg"; "gif" -> "image/gif"
            "webp" -> "image/webp"; "heic" -> "image/heic"; "pdf" -> "application/pdf"
            "txt", "log" -> "text/plain"; "md" -> "text/markdown"; "json" -> "application/json"
            "zip" -> "application/zip"; "mp4", "m4v" -> "video/mp4"; "mov" -> "video/quicktime"
            "mp3" -> "audio/mpeg"; "m4a" -> "audio/mp4"; "wav" -> "audio/wav"; else -> null
        }
    }
}
