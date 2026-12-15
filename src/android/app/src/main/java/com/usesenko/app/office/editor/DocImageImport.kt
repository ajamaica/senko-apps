package com.usesenko.app.office.editor

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Paint
import androidx.exifinterface.media.ExifInterface
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import kotlin.math.roundToInt

/**
 * Turns picked bytes into what a document stores (plan "Formats"): PNG or
 * JPEG only. A JPEG or PNG whose long edge is at most 4096 px and which is
 * upright (EXIF orientation 1) is kept as is; anything else is re-encoded as
 * JPEG at quality 0.85 with a long edge of at most 2048 px. Decoding is
 * downsampled with `inSampleSize`, so a large photo is never decoded at full
 * size. Runs off the main thread. iOS mirror: DocImageImport.swift.
 */
object DocImageImport {
    class Prepared(
        val data: ByteArray,
        /** "png" or "jpeg". */
        val ext: String,
        /** The upright size in pixels, for OfficeLooks.pictureWidth. */
        val pixelWidth: Int,
        val pixelHeight: Int,
    )

    const val KEEP_LIMIT = 4096
    const val REENCODE_LIMIT = 2048
    const val QUALITY = 85

    /** The picture's stored size and type, read from its header only; null when it isn't a picture. */
    private fun bounds(data: ByteArray): BitmapFactory.Options? {
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(data, 0, data.size, options)
        return options.takeIf { it.outWidth > 0 && it.outHeight > 0 }
    }

    /** The EXIF orientation (1–8; 1 is upright), 1 when there is none. */
    fun orientation(data: ByteArray): Int = runCatching {
        ExifInterface(ByteArrayInputStream(data)).getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
    }.getOrDefault(ExifInterface.ORIENTATION_NORMAL).takeIf { it in 1..8 } ?: ExifInterface.ORIENTATION_NORMAL

    /**
     * Null when [data] isn't a picture Android can read. [reencode] forces the
     * JPEG path (a camera capture has no source format to keep).
     */
    fun prepare(data: ByteArray, reencode: Boolean = false): Prepared? {
        val bounds = bounds(data) ?: return null
        val ext = when (bounds.outMimeType) {
            "image/jpeg" -> "jpeg"
            "image/png" -> "png"
            else -> null
        }
        // A rotated or mirrored picture (EXIF orientation other than 1) is re-encoded
        // upright, so readers that ignore EXIF don't show it squashed or turned.
        val orientation = orientation(data)
        if (!reencode && ext != null && maxOf(bounds.outWidth, bounds.outHeight) <= KEEP_LIMIT && orientation == 1) {
            return Prepared(data, ext, bounds.outWidth, bounds.outHeight)
        }
        val longEdge = minOf(REENCODE_LIMIT, maxOf(bounds.outWidth, bounds.outHeight))
        val bitmap = decode(data, background = Color.WHITE) { width, height ->
            // JPEG has no transparency: transparent areas become white, as on the page.
            if (width >= height) longEdge to maxOf(1, (height.toDouble() * longEdge / width).roundToInt())
            else maxOf(1, (width.toDouble() * longEdge / height).roundToInt()) to longEdge
        } ?: return null
        try {
            val out = ByteArrayOutputStream()
            if (!bitmap.compress(Bitmap.CompressFormat.JPEG, QUALITY, out)) return null
            return Prepared(out.toByteArray(), "jpeg", bitmap.width, bitmap.height)
        } finally {
            bitmap.recycle()
        }
    }

    /**
     * [data] drawn upright at exactly [width]×[height] pixels, from a decode
     * downsampled to no less than that. Null when it can't be decoded.
     */
    fun decode(data: ByteArray, width: Int, height: Int): Bitmap? = decode(data) { _, _ -> width to height }

    /** Out of memory is a picture that can't be drawn now (a box), never a crash. */
    private inline fun <T> orNullWhenOutOfMemory(work: () -> T?): T? = try {
        work()
    } catch (_: OutOfMemoryError) {
        null
    }

    /**
     * Decodes [data] upright at the size [target] picks from its upright size,
     * with `inSampleSize` the largest power of two that keeps the decode at
     * least that size, then scales it to the exact size.
     */
    private fun decode(data: ByteArray, background: Int? = null, target: (Int, Int) -> Pair<Int, Int>): Bitmap? =
        orNullWhenOutOfMemory { decodeOrThrow(data, background, target) }

    private fun decodeOrThrow(data: ByteArray, background: Int?, target: (Int, Int) -> Pair<Int, Int>): Bitmap? {
        val bounds = bounds(data) ?: return null
        val orientation = orientation(data)
        val swapped = orientation in 5..8
        val uprightWidth = if (swapped) bounds.outHeight else bounds.outWidth
        val uprightHeight = if (swapped) bounds.outWidth else bounds.outHeight
        val (width, height) = target(uprightWidth, uprightHeight)
        if (width < 1 || height < 1) return null
        var sample = 1
        while (uprightWidth / (sample * 2) >= width && uprightHeight / (sample * 2) >= height) sample *= 2
        val decoded = runCatching {
            BitmapFactory.decodeByteArray(data, 0, data.size, BitmapFactory.Options().apply { inSampleSize = sample })
        }.getOrNull() ?: return null
        try {
            val matrix = upright(orientation, decoded.width.toFloat(), decoded.height.toFloat())
            val decodedUprightWidth = if (swapped) decoded.height else decoded.width
            val decodedUprightHeight = if (swapped) decoded.width else decoded.height
            matrix.postScale(width.toFloat() / decodedUprightWidth, height.toFloat() / decodedUprightHeight)
            val result = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(result)
            background?.let(canvas::drawColor)
            canvas.drawBitmap(decoded, matrix, Paint(Paint.FILTER_BITMAP_FLAG or Paint.ANTI_ALIAS_FLAG))
            return result
        } finally {
            decoded.recycle()
        }
    }

    /** Maps a stored [width]×[height] picture with EXIF [orientation] onto its upright frame. */
    private fun upright(orientation: Int, width: Float, height: Float): Matrix {
        // x' = a·x + b·y + c, y' = d·x + e·y + f
        val values = when (orientation) {
            2 -> floatArrayOf(-1f, 0f, width, 0f, 1f, 0f) // mirrored
            3 -> floatArrayOf(-1f, 0f, width, 0f, -1f, height) // turned 180°
            4 -> floatArrayOf(1f, 0f, 0f, 0f, -1f, height) // flipped
            5 -> floatArrayOf(0f, 1f, 0f, 1f, 0f, 0f) // transposed
            6 -> floatArrayOf(0f, -1f, height, 1f, 0f, 0f) // turned 90° clockwise
            7 -> floatArrayOf(0f, -1f, height, -1f, 0f, width) // transversed
            8 -> floatArrayOf(0f, 1f, 0f, -1f, 0f, width) // turned 90° counter-clockwise
            else -> floatArrayOf(1f, 0f, 0f, 0f, 1f, 0f)
        }
        return Matrix().apply { setValues(values + floatArrayOf(0f, 0f, 1f)) }
    }
}
