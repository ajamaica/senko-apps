package com.usesenko.app.ui.chat.engine.actions

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.webkit.MimeTypeMap
import com.usesenko.app.data.model.MediaRef
import java.io.ByteArrayOutputStream
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * File work behind a send: where attachments land, how they are named, how
 * they are described to the model and how stored parts refer to them.
 */
internal object AttachmentFiles {

    /** The uploads folder as the sandbox sees it. */
    const val SANDBOX_UPLOADS = "/var/senko/attachments/uploads"
    private const val SANDBOX_ROOT = "/var/senko/"

    private const val MODEL_IMAGE_MAX_EDGE = 2000
    private const val MODEL_IMAGE_QUALITY = 85
    private const val FALLBACK_IMAGE_NAME = "image.jpg"

    /** The session's uploads folder on the host (not created here). */
    fun uploadsDir(filesDir: File, sessionId: String): File =
        File(filesDir, "senko-sessions/$sessionId/attachments/uploads")

    /** Platform MIME for the lowercased extension of [fileName], or null. */
    fun platformMimeFor(fileName: String): String? {
        val extension = fileName.substringAfterLast('.', "").lowercase()
        if (extension.isEmpty()) return null
        return MimeTypeMap.getSingleton()?.getMimeTypeFromExtension(extension)
    }

    /** [raw] reduced to a plain file name of letters, digits, `.`, `_` and `-`. */
    fun safeName(raw: String): String {
        val base = raw.substringAfterLast('/').substringAfterLast('\\')
        if (base.isBlank()) return FALLBACK_IMAGE_NAME
        // Per code point, so a character outside the BMP (an emoji) gives one `_`.
        val out = StringBuilder(base.length)
        base.codePoints().forEach { cp ->
            val allowed = cp in 'A'.code..'Z'.code || cp in 'a'.code..'z'.code || cp in '0'.code..'9'.code ||
                cp == '.'.code || cp == '_'.code || cp == '-'.code
            if (allowed) out.appendCodePoint(cp) else out.append('_')
        }
        return out.toString()
    }

    /** A file in [dir] named [name], or `stem_1.ext`, `stem_2.ext`, … when taken. */
    fun unusedFile(dir: File, name: String): File {
        val first = File(dir, name)
        if (!first.exists()) return first
        val dot = name.lastIndexOf('.')
        val stem = if (dot > 0) name.substring(0, dot) else name
        val extension = if (dot > 0) name.substring(dot) else ""
        var n = 1
        while (true) {
            val candidate = File(dir, "${stem}_$n$extension")
            if (!candidate.exists()) return candidate
            n++
        }
    }

    /** Sandbox path of a file written to the uploads folder. */
    fun sandboxPath(file: File): String = "$SANDBOX_UPLOADS/${file.name}"

    /** One file of the inventory: its sandbox path and size in bytes. */
    data class Upload(val sandboxPath: String, val size: Long)

    /** The `<user-attached-files>` block for [uploads], or null when there are none. */
    fun inventory(uploads: List<Upload>, sentAt: Date): String? {
        if (uploads.isEmpty()) return null
        val stamp = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.US)
            .apply { timeZone = TimeZone.getTimeZone("UTC") }
            .format(sentAt)
        return buildString {
            append("<user-attached-files>\n")
            for (upload in uploads) {
                val url = "senko://" + upload.sandboxPath.removePrefix(SANDBOX_ROOT)
                append("  <file path=\"").append(upload.sandboxPath)
                append("\" url=\"").append(url)
                append("\" size=\"").append(upload.size)
                append("\" modified=\"").append(stamp)
                append("\" />\n")
            }
            append("</user-attached-files>")
        }
    }

    /**
     * A stored `mediaRef` part for [ref]. [quote] JSON-quotes a string;
     * [linuxPath] is the sandbox copy, written only when there is one.
     */
    fun mediaRefPart(ref: MediaRef, linuxPath: String?, quote: (String) -> String): String = buildString {
        append("{\"type\":\"mediaRef\",\"value\":{")
        append("\"id\":").append(quote(ref.id))
        append(",\"relativePath\":").append(quote(ref.relativePath))
        append(",\"mimeType\":").append(quote(ref.mimeType))
        ref.originalFileName?.let { append(",\"originalFileName\":").append(quote(it)) }
        linuxPath?.let { append(",\"linuxPath\":").append(quote(it)) }
        append("}}")
    }

    /**
     * Image bytes for the model: [original] when its longer edge is at most
     * 2000 px or it cannot be decoded (an out-of-memory decode included),
     * else a scaled re-encode. PNG is chosen only for a lowercase `png` MIME.
     */
    fun modelImageBytes(original: ByteArray, mimeType: String): ByteArray = try {
        val decoded = BitmapFactory.decodeByteArray(original, 0, original.size)
        if (decoded == null) {
            original
        } else {
            val longEdge = max(decoded.width, decoded.height)
            if (longEdge <= MODEL_IMAGE_MAX_EDGE) {
                decoded.recycle()
                original
            } else {
                val ratio = MODEL_IMAGE_MAX_EDGE.toDouble() / longEdge
                val width = (decoded.width * ratio).roundToInt().coerceAtLeast(1)
                val height = (decoded.height * ratio).roundToInt().coerceAtLeast(1)
                val scaled = Bitmap.createScaledBitmap(decoded, width, height, true)
                val format = if (mimeType.contains("png")) Bitmap.CompressFormat.PNG else Bitmap.CompressFormat.JPEG
                val out = ByteArrayOutputStream()
                scaled.compress(format, MODEL_IMAGE_QUALITY, out)
                if (scaled !== decoded) scaled.recycle()
                decoded.recycle()
                out.toByteArray()
            }
        }
    } catch (_: Exception) {
        original
    } catch (_: OutOfMemoryError) {
        original
    }
}
