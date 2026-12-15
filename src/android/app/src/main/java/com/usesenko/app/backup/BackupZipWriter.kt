package com.usesenko.app.backup

import java.io.File
import java.io.OutputStream
import java.util.zip.CRC32
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

/** Count limits and byte limits apply to the complete archive, including its directory. */
internal class BackupZipWriter(
    private val maxEntries: Int = MAX_ENTRIES,
    private val maxBytes: Long = MAX_BYTES,
) {
    init {
        require(maxEntries in 0..MAX_ENTRIES)
        require(maxBytes in 0..MAX_BYTES)
    }

    private data class Member(val file: File, val name: String)

    fun archive(staging: File, destination: File) {
        val base = staging.canonicalFile
        val members = base.walkTopDown().filter(File::isFile)
            .map { Member(it, it.relativeTo(base).path.replace(File.separatorChar, '/')) }
            .sortedBy(Member::name).toList()
        checkEntryCount(members.size, maxEntries)
        // Retain the payload preflight so known oversized inputs fail before
        // opening the destination. The stream guard also covers record overhead.
        var total = 0L
        for (member in members) {
            val size = member.file.length()
            if (size > maxBytes - total) throw BackupZip.ZipException(
                "Package payload exceeds the $maxBytes-byte classic-ZIP limit."
            )
            total += size
        }
        val buffer = ByteArray(BACKUP_ZIP_BUFFER_BYTES)
        BackupCompressionProbe().use { probe ->
            ZipOutputStream(BackupZipOutput(destination.outputStream().buffered(), maxBytes)).use { zip ->
                for (member in members) write(zip, member, buffer, probe)
            }
        }
    }

    private fun write(zip: ZipOutputStream, member: Member, buffer: ByteArray, probe: BackupCompressionProbe) {
        val size = member.file.length()
        if (size > maxBytes) throw BackupZip.ZipException(
            "Package member '${member.name}' exceeds the $maxBytes-byte classic-ZIP limit."
        )
        var stored = size > MAX_DEFLATE_BYTES
        val crc = CRC32()
        // Probe and checksum share one input pass and one archive-wide buffer.
        member.file.inputStream().use { input ->
            var sampled = 0
            if (!stored) {
                sampled = input.readBackupPrefix(buffer, minOf(size, PROBE_BYTES.toLong()).toInt())
                stored = probe.shouldStore(buffer, sampled)
                if (stored) crc.update(buffer, 0, sampled)
            }
            if (stored) copyBackupBytes(input, buffer, maxBytes - sampled) { bytes, count -> crc.update(bytes, 0, count) }
        }
        val entry = ZipEntry(member.name).apply {
            method = if (stored) ZipEntry.STORED else ZipEntry.DEFLATED
            if (stored) {
                this.size = size
                compressedSize = size
                this.crc = crc.value
            }
            time = member.file.lastModified()
        }
        zip.putNextEntry(entry)
        member.file.inputStream().use { input ->
            // A file growing during packaging must not bypass either the
            // classic-ZIP member bound or iOS's whole-member inflate cap.
            copyBackupBytes(input, buffer, if (stored) maxBytes else MAX_DEFLATE_BYTES) { bytes, count ->
                zip.write(bytes, 0, count)
            }
        }
        zip.closeEntry()
    }

    companion object {
        // 0xFFFF is the sentinel itself: ZipOutputStream promotes at >= 65,535.
        const val MAX_ENTRIES = 65_534
        const val MAX_BYTES = 0xFFFF_FFFEL
        const val MAX_DEFLATE_BYTES = 32L * 1024 * 1024
        const val PROBE_BYTES = 64 * 1024

        internal fun checkEntryCount(count: Int, limit: Int = MAX_ENTRIES) {
            if (count > limit) throw BackupZip.ZipException(
                "Package would hold $count files; the cross-platform ZIP format requires fewer than ${limit + 1} entries."
            )
        }
    }
}

/** Bounds every ZIP byte, including headers emitted by finish()/close(). */
internal class BackupZipOutput(private val sink: OutputStream, private val limit: Long) : OutputStream() {
    private var written = 0L
    private var exceeded = false

    private fun reserve(count: Int) {
        if (exceeded || count.toLong() > limit - written) {
            exceeded = true
            throw BackupZip.ZipException("Package exceeds the $limit-byte classic-ZIP archive limit, including ZIP records.")
        }
    }

    override fun write(value: Int) {
        reserve(1)
        sink.write(value)
        written++
    }

    override fun write(bytes: ByteArray, offset: Int, length: Int) {
        require(offset >= 0 && length >= 0 && offset <= bytes.size - length)
        reserve(length)
        sink.write(bytes, offset, length)
        written += length
    }

    override fun flush() = sink.flush()
    override fun close() = sink.close()
}
