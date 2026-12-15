package com.usesenko.app.backup

import java.io.Closeable
import java.util.zip.Deflater

/** One compressor and bounded scratch buffer reused across an archive's probes. */
internal class BackupCompressionProbe : Closeable {
    private val compressor = Deflater(Deflater.DEFAULT_COMPRESSION, true)
    private val output = ByteArray(64 * 1024)

    fun shouldStore(bytes: ByteArray, length: Int): Boolean {
        require(length in 0..bytes.size)
        if (length == 0 || INCOMPRESSIBLE_MAGIC.any { magic ->
            length >= magic.size && magic.indices.all { bytes[it] == magic[it] }
        }) return true
        if (length >= 8 && bytes[4] == 0x66.toByte() && bytes[5] == 0x74.toByte() &&
            bytes[6] == 0x79.toByte() && bytes[7] == 0x70.toByte()) return true

        compressor.reset()
        compressor.setInput(bytes, 0, length)
        compressor.finish()
        val threshold = length.toLong() * 95 / 100
        var compressed = 0L
        while (!compressor.finished()) {
            val count = compressor.deflate(output)
            compressed += count
            if (compressed > threshold) return true
            if (count == 0 && !compressor.finished()) return true
        }
        return false
    }

    override fun close() = compressor.end()

    private companion object {
        private fun signature(vararg values: Int) = ByteArray(values.size) { values[it].toByte() }

        // Leading bytes of formats that are already compressed; deflating them again rarely pays.
        val INCOMPRESSIBLE_MAGIC: List<ByteArray> = listOf(
            signature(0xFF, 0xD8, 0xFF), // JPEG
            signature(0x89, 0x50, 0x4E, 0x47), // PNG
            signature(0x47, 0x49, 0x46, 0x38), // GIF
            signature(0x52, 0x49, 0x46, 0x46), // RIFF: WebP, WAV, AVI
            signature(0x50, 0x4B, 0x03, 0x04), // ZIP
            signature(0x25, 0x50, 0x44, 0x46), // PDF
            signature(0x49, 0x44, 0x33), // MP3 with ID3
            signature(0xFF, 0xFB), // MP3 frame
            signature(0x4F, 0x67, 0x67, 0x53), // Ogg
            signature(0x66, 0x4C, 0x61, 0x43), // FLAC
            signature(0x1A, 0x45, 0xDF, 0xA3), // Matroska, WebM
            signature(0x42, 0x5A, 0x68), // bzip2
            signature(0x1F, 0x8B), // gzip
            signature(0xFD, 0x37, 0x7A, 0x58, 0x5A), // xz
            signature(0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C), // 7z
            signature(0x52, 0x61, 0x72, 0x21), // RAR
        )
    }
}
