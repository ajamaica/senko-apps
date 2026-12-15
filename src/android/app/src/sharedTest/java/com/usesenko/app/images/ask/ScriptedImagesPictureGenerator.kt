package com.usesenko.app.images.ask

import kotlinx.coroutines.delay
import java.io.ByteArrayOutputStream
import java.io.DataOutputStream
import java.util.zip.CRC32
import java.util.zip.Deflater
import java.util.zip.DeflaterOutputStream

/**
 * A fake senko_picture shared by the JVM tests and the instrumented tests, never the release app: a solid ember PNG of the
 * requested size after [delayMs]. [failure] throws that message instead. [requests] records each request, its reference
 * included (null for a new picture). iOS twin: ScriptedImagesPictureGenerator in ImagesAskPictures.swift.
 */
class ScriptedImagesPictureGenerator(
    private val delayMs: Long = 5,
    var failure: String? = null,
) : ImagesPictureGenerator {
    data class Request(val prompt: String, val size: String, val quality: String, val reference: ByteArray?)

    val requests = mutableListOf<Request>()

    override suspend fun generate(prompt: String, size: String, quality: String): ByteArray = answer(Request(prompt, size, quality, null))

    override suspend fun edit(prompt: String, reference: ByteArray, size: String, quality: String): ByteArray =
        answer(Request(prompt, size, quality, reference))

    private suspend fun answer(request: Request): ByteArray {
        requests += request
        if (delayMs > 0) delay(delayMs)
        failure?.let { throw IllegalStateException(it) }
        val (width, height) = ImagesAskRaster.dimensions(request.size) ?: (1024 to 1024)
        return png(width, height)
    }

    companion object {
        /** Senko's ember, opaque. */
        const val EMBER = 0xFFAF451F.toInt()

        /** A solid [color] (ARGB) PNG, encoded without android.graphics so the JVM tests can use it. */
        fun png(width: Int, height: Int, color: Int = EMBER): ByteArray {
            val row = ByteArray(1 + width * 4)
            for (x in 0 until width) {
                row[1 + x * 4] = (color shr 16).toByte()
                row[2 + x * 4] = (color shr 8).toByte()
                row[3 + x * 4] = color.toByte()
                row[4 + x * 4] = (color ushr 24).toByte()
            }
            val raw = ByteArrayOutputStream()
            DeflaterOutputStream(raw, Deflater(Deflater.BEST_SPEED)).use { out -> repeat(height) { out.write(row) } }
            val file = ByteArrayOutputStream()
            val data = DataOutputStream(file)
            data.write(byteArrayOf(0x89.toByte(), 'P'.code.toByte(), 'N'.code.toByte(), 'G'.code.toByte(), 13, 10, 26, 10))
            fun chunk(type: String, body: ByteArray) {
                data.writeInt(body.size)
                val typed = type.toByteArray(Charsets.US_ASCII) + body
                data.write(typed)
                data.writeInt(CRC32().apply { update(typed) }.value.toInt())
            }
            val header = ByteArrayOutputStream()
            DataOutputStream(header).apply { writeInt(width); writeInt(height); write(byteArrayOf(8, 6, 0, 0, 0)) }
            chunk("IHDR", header.toByteArray())
            chunk("IDAT", raw.toByteArray())
            chunk("IEND", ByteArray(0))
            return file.toByteArray()
        }
    }
}
