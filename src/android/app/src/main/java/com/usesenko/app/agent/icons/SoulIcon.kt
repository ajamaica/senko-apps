package com.usesenko.app.agent

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.util.Base64
import java.io.ByteArrayOutputStream
import java.io.File

/** Storage and input contracts for a Soul's inline identity image. */
object SoulIcon {
    const val DATA_URI_PREFIX = "data:image/png;base64,"
    const val STORED_PIXELS = 96
    const val MAX_DATA_URI_CHARS = 65536
    const val CORNER_RADIUS_FRACTION = 0.22f

    enum class Rejection { UNREADABLE, TOO_LARGE }
    sealed class EncodeResult {
        data class Success(val dataUri: String) : EncodeResult()
        data class Failure(val reason: Rejection) : EncodeResult()
    }
    sealed class Source {
        data class Bytes(val data: ByteArray) : Source() {
            override fun equals(other: Any?) = other is Bytes && data.contentEquals(other.data)
            override fun hashCode() = data.contentHashCode()
        }
        data class LinuxPath(val path: String) : Source()
        data class Unsupported(val reason: String) : Source()
    }

    fun isDataUri(value: String) = value.startsWith(DATA_URI_PREFIX)

    /** Crop before reducing; never enlarge a small image or recycle the caller's bitmap. */
    fun encode(bitmap: Bitmap): EncodeResult {
        val edge = minOf(bitmap.width, bitmap.height)
        val square = if (bitmap.width == bitmap.height) bitmap else
            Bitmap.createBitmap(bitmap, (bitmap.width - edge) / 2, (bitmap.height - edge) / 2, edge, edge)
        val stored = if (edge > STORED_PIXELS)
            Bitmap.createScaledBitmap(square, STORED_PIXELS, STORED_PIXELS, true) else square
        try {
            val buffer = ByteArrayOutputStream()
            if (!stored.compress(Bitmap.CompressFormat.PNG, 100, buffer)) return EncodeResult.Failure(Rejection.UNREADABLE)
            val uri = DATA_URI_PREFIX + Base64.encodeToString(buffer.toByteArray(), Base64.NO_WRAP)
            return if (uri.length > MAX_DATA_URI_CHARS) EncodeResult.Failure(Rejection.TOO_LARGE) else EncodeResult.Success(uri)
        } finally {
            if (stored !== bitmap && stored !== square) stored.recycle()
            if (square !== bitmap) square.recycle()
        }
    }

    fun decode(value: String): Bitmap? {
        if (!isDataUri(value)) return null
        return try {
            val bytes = Base64.decode(value.substring(DATA_URI_PREFIX.length), Base64.DEFAULT)
            BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
        } catch (_: Exception) { null }
    }

    fun classifySource(raw: String): Source {
        val text = raw.trim()
        if (text.startsWith("http://", true) || text.startsWith("https://", true))
            return Source.Unsupported("remote URLs aren't supported on Android — download the file first, then pass a path like /var/senko/attachments/icon.png")
        if (text.startsWith("data:")) {
            val comma = text.indexOf(',')
            if (comma < 0 || !text.substring(0, comma).contains(";base64"))
                return Source.Unsupported("only base64 data URIs are supported")
            return bytesOrReason(text.substring(comma + 1), "the data URI's base64 could not be decoded")
        }
        if (text.startsWith("senko://")) {
            val path = text.removePrefix("senko://").trimStart('/')
            return if (path.isEmpty()) Source.Unsupported("empty senko:// path") else Source.LinuxPath("/var/senko/$path")
        }
        if (text.startsWith('/')) return Source.LinuxPath(text)
        if (text.length >= 32 && text.all { it in 'a'..'z' || it in 'A'..'Z' || it in '0'..'9' || it in "+/=" })
            return bytesOrReason(text, "that base64 could not be decoded")
        return Source.Unsupported("not an emoji, a data URI, base64, a senko:// resource or a /var/senko path")
    }

    private fun bytesOrReason(text: String, reason: String): Source = try {
        val bytes = Base64.decode(text, Base64.DEFAULT)
        if (bytes.isEmpty()) Source.Unsupported(reason) else Source.Bytes(bytes)
    } catch (_: Exception) { Source.Unsupported(reason) }

    val ALLOWED_LINUX_ROOTS = listOf("attachments", "workspace", "offloads", "shared", "memory", "skills").map { "/var/senko/$it" }

    fun isContained(candidate: File, root: File): Boolean = try {
        val base = root.canonicalPath
        val path = candidate.canonicalPath
        path == base || path.startsWith(base + File.separator)
    } catch (_: Exception) { false }

    val SUGGESTED_EMOJI = listOf("✨", "🤖", "🐱", "🦊", "🐧", "🦉", "🌟", "⚡", "🧠", "💡", "🔮", "🚀", "🌊", "🍀", "🎯", "🐳")

    fun normalizeEmojiInput(input: String): String = graphemeClusters(input).lastOrNull(::isEmojiGlyph).orEmpty()

    fun isEmojiGlyph(cluster: String): Boolean {
        val points = cluster.codePoints().toArray()
        if (points.isEmpty()) return false
        if (points.size == 1) return defaultEmoji(points[0])
        return points.all(::regional) || points.any { defaultEmoji(it) || it == 0x200d || it == 0x20e3 || it == 0xfe0f }
    }

    /** The shared emoji subset has deliberate boundaries independent of the host ICU version. */
    fun graphemeClusters(input: String): List<String> {
        val points = input.codePoints().toArray()
        val clusters = ArrayList<String>()
        var position = 0
        while (position < points.size) {
            val start = position++
            if (regional(points[start]) && position < points.size && regional(points[position])) {
                position++
            } else {
                while (position < points.size) {
                    when {
                        attachment(points[position]) -> position++
                        points[position] == 0x200d && position + 1 < points.size -> position += 2
                        else -> break
                    }
                }
            }
            clusters.add(String(points, start, position - start))
        }
        return clusters
    }

    private fun regional(cp: Int) = cp in 0x1f1e6..0x1f1ff
    private fun attachment(cp: Int) = cp in 0x300..0x36f || cp in 0xfe0e..0xfe0f || cp == 0x20e3 || cp in 0x1f3fb..0x1f3ff || cp in 0xe0020..0xe007f
    private fun defaultEmoji(cp: Int) = presentationRanges.any { cp in it }

    // Inclusive ranges captured through the public single-scalar predicate.
    private val presentationRanges = listOf(
        0x231a..0x231b, 0x23e9..0x23ec, 0x23f0..0x23f0, 0x23f3..0x23f3,
        0x25fd..0x25fe, 0x2614..0x2615, 0x2648..0x2653, 0x267f..0x267f,
        0x2693..0x2693, 0x26a1..0x26a1, 0x26aa..0x26ab, 0x26bd..0x26be,
        0x26c4..0x26c5, 0x26ce..0x26ce, 0x26d4..0x26d4, 0x26ea..0x26ea,
        0x26f2..0x26f3, 0x26f5..0x26f5, 0x26fa..0x26fa, 0x26fd..0x26fd,
        0x2705..0x2705, 0x270a..0x270b, 0x2728..0x2728, 0x274c..0x274c,
        0x274e..0x274e, 0x2753..0x2755, 0x2757..0x2757, 0x2795..0x2797,
        0x27b0..0x27b0, 0x27bf..0x27bf, 0x2b1b..0x2b1c, 0x2b50..0x2b50,
        0x2b55..0x2b55, 0x1f004..0x1f0cf, 0x1f18e..0x1f19a, 0x1f200..0x1f251,
        0x1f300..0x1f320, 0x1f32d..0x1f335, 0x1f337..0x1f37c, 0x1f37e..0x1f393,
        0x1f3a0..0x1f3ca, 0x1f3cf..0x1f3d3, 0x1f3e0..0x1f3f0, 0x1f3f4..0x1f3f4,
        0x1f3f8..0x1f43e, 0x1f440..0x1f4fc, 0x1f4ff..0x1f53d, 0x1f54b..0x1f54e,
        0x1f550..0x1f567, 0x1f57a..0x1f57a, 0x1f595..0x1f596, 0x1f5a4..0x1f5a4,
        0x1f5fb..0x1f64f, 0x1f680..0x1f6c5, 0x1f6cc..0x1f6cc, 0x1f6d0..0x1f6d2,
        0x1f6eb..0x1f6ec, 0x1f6f4..0x1f6fc, 0x1f7e0..0x1f7eb, 0x1f90c..0x1f93a,
        0x1f93c..0x1f945, 0x1f947..0x1f978, 0x1f97a..0x1f9cb, 0x1f9cd..0x1f9ff,
        0x1fa70..0x1faff
    )
}
