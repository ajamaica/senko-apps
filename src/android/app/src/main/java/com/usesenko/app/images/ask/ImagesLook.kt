package com.usesenko.app.images.ask

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.ByteArrayOutputStream
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * The photo as Ask Senko sees it: a small JPEG of what the canvas shows, and measurements of the same pixels for a model
 * that can't take pictures. iOS twin: Images/Ask/ImagesLook.swift; both measure as src/shared/images/look-cases.json.
 */
class ImagesLook(val jpeg: ByteArray, val measurements: Map<String, Int>) {
    companion object {
        /** The picture's long side: enough to judge light, color and content without spending the chat's window on it. */
        private const val MAX_EDGE = 1024
        /** Pixels below this alpha count as transparent. */
        private const val OPAQUE = 250
        private const val QUALITY = 80

        suspend fun render(image: Bitmap): ImagesLook = withContext(Dispatchers.Default) {
            val scale = min(1.0, MAX_EDGE.toDouble() / max(image.width, image.height))
            val width = max(1, (image.width * scale).roundToInt())
            val height = max(1, (image.height * scale).roundToInt())
            // The canvas's own bitmap comes back when nothing had to shrink: it is never recycled here.
            val small = Bitmap.createScaledBitmap(image, width, height, true)
            val flat = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
            try {
                val pixels = IntArray(width * height)
                small.getPixels(pixels, 0, width, 0, 0, width, height)
                // JPEG has no transparency: white behind it, as paper.
                Canvas(flat).apply { drawColor(Color.WHITE); drawBitmap(small, 0f, 0f, null) }
                val out = ByteArrayOutputStream()
                check(flat.compress(Bitmap.CompressFormat.JPEG, QUALITY, out)) { "the photo couldn't be drawn" } // l10n-ok: caught by the host
                ImagesLook(out.toByteArray(), measure(pixels))
            } finally {
                flat.recycle()
                if (small !== image) small.recycle()
            }
        }

        /**
         * Brightness, contrast (the 5th to the 95th percentile), saturation, clipping, the average color, warmth and tint of
         * ARGB [pixels].
         */
        fun measure(pixels: IntArray): Map<String, Int> {
            if (pixels.isEmpty()) return emptyMap()
            val histogram = IntArray(256)
            var count = 0
            var light = 0L
            var red = 0L
            var green = 0L
            var blue = 0L
            var saturation = 0.0
            for (pixel in pixels) {
                if (pixel ushr 24 < OPAQUE) continue
                val r = pixel shr 16 and 0xFF
                val g = pixel shr 8 and 0xFF
                val b = pixel and 0xFF
                val level = (2126 * r + 7152 * g + 722 * b) / 10_000
                histogram[level]++
                count++
                light += level
                red += r
                green += g
                blue += b
                val top = max(r, max(g, b))
                if (top > 0) saturation += (top - min(r, min(g, b))) * 100.0 / top
            }
            val transparent = rounded((pixels.size - count) * 100.0 / pixels.size)
            if (count == 0) return mapOf("transparent" to transparent)
            fun percentile(share: Int): Int {
                val need = max(1L, (count.toLong() * share + 99) / 100)
                var seen = 0L
                for (level in histogram.indices) {
                    seen += histogram[level]
                    if (seen >= need) return level
                }
                return 255
            }
            val n = count.toDouble()
            val r = red / n
            val g = green / n
            val b = blue / n
            return linkedMapOf(
                "transparent" to transparent,
                "brightness" to rounded(light / n * 100 / 255),
                "contrast" to rounded((percentile(95) - percentile(5)) * 100.0 / 255),
                "saturation" to rounded(saturation / n),
                "black" to rounded(histogram.take(5).sum() * 100.0 / n),
                "white" to rounded(histogram.drop(251).sum() * 100.0 / n),
                "red" to rounded(r),
                "green" to rounded(g),
                "blue" to rounded(b),
                "warmth" to rounded(r - b),
                "tint" to rounded(g - (r + b) / 2),
            )
        }

        /** Halves round up, below zero too, as iOS. */
        private fun rounded(value: Double): Int = floor(value + 0.5).toInt()
    }
}
