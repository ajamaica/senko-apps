package com.usesenko.app.ui.chat.messages

import android.graphics.Bitmap
import android.graphics.BitmapFactory

/** Screenshots can be far larger than the view they fill, so they are decoded near the size shown. */
internal object BoundedBitmap {

    /**
     * One decode: the first of [paths] that decodes, near the wanted size. It is the producer's
     * key as a whole, because a sheet or window that grows needs a sharper decode of the same file.
     */
    data class Request(val paths: List<String>, val wantWidth: Int, val wantHeight: Int) {
        fun decode(): Bitmap? = paths.firstNotNullOfOrNull { decode(it, wantWidth, wantHeight) }
    }

    /** The largest power of two that keeps a [width] by [height] image at least the wanted size. */
    fun sampleSize(width: Int, height: Int, wantWidth: Int, wantHeight: Int): Int {
        if (width <= 0 || height <= 0 || wantWidth <= 0 || wantHeight <= 0) return 1
        var size = 1
        while (width / (size * 2) >= wantWidth && height / (size * 2) >= wantHeight) size *= 2
        return size
    }

    /** Blocking. Null for a missing or unreadable file, and when memory runs out. */
    fun decode(path: String, wantWidth: Int, wantHeight: Int): Bitmap? = try {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(path, bounds)
        val sample = sampleSize(bounds.outWidth, bounds.outHeight, wantWidth, wantHeight)
        BitmapFactory.decodeFile(path, BitmapFactory.Options().apply { inSampleSize = sample })
    } catch (_: Exception) {
        null
    } catch (_: OutOfMemoryError) {
        null
    }
}
