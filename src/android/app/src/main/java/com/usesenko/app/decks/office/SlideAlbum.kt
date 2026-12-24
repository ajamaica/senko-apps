package com.usesenko.app.decks.office

import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * Photo Album's rules and its `insert.photoAlbum` params. A command's input is capped at 16 MiB of JSON, so each photo
 * is sent as a JPEG no larger than [MAX_SIDE] on its long side, at most [MAX_PHOTOS] of them, and no more are added
 * once their bytes reach [MAX_BYTES]. Pure; iOS twin: SlideAlbum.swift.
 */
object SlideAlbum {
    const val MAX_PHOTOS = 24
    const val MAX_SIDE = 1600
    const val MAX_BYTES = 10L * 1024 * 1024
    const val JPEG_QUALITY = 80

    /** The picture layouts, in the sheet's order; [token] is the engine's. */
    enum class Layout(val token: String) {
        FIT("fit"), ONE("1"), TWO("2"), FOUR("4"), ONE_TITLE("1title"), TWO_TITLE("2title"), FOUR_TITLE("4title")
    }

    /** The frame shapes, in the sheet's order; [token] is the engine's. */
    enum class Frame(val token: String) { NONE("none"), RECT("rect"), ROUNDED("rounded"), SIMPLE("simple") }

    data class Photo(val name: String, val jpeg: ByteArray)

    /** A frame is not offered with Fit to slide (the picture fills the slide). */
    fun offersFrame(layout: Layout): Boolean = layout != Layout.FIT

    /** [width] × [height] scaled down so its long side is at most [MAX_SIDE]; never scaled up, never under 1 px. */
    fun scaled(width: Int, height: Int): Pair<Int, Int> {
        val long = max(width, height)
        if (long <= MAX_SIDE || long <= 0) return max(width, 1) to max(height, 1)
        val factor = MAX_SIDE.toDouble() / long
        return max((width * factor).roundToInt(), 1) to max((height * factor).roundToInt(), 1)
    }

    /** The power-of-two sample size that decodes a [width] × [height] picture no smaller than [MAX_SIDE] on its long side. */
    fun sampleSize(width: Int, height: Int): Int {
        var sample = 1
        while (max(width, height) / (sample * 2) >= MAX_SIDE) sample *= 2
        return sample
    }

    /**
     * How many of the photos (their encoded [sizes], in order) the album takes: at most [MAX_PHOTOS], and none after
     * the total has reached [MAX_BYTES] (the photo that reaches it is the last one in).
     */
    fun taken(sizes: List<Int>): Int {
        var total = 0L
        var count = 0
        for (size in sizes) {
            if (count >= MAX_PHOTOS || total >= MAX_BYTES) break
            total += size
            count++
        }
        return count
    }

    /** `insert.photoAlbum`'s params; the frame is `none` with Fit to slide whatever was chosen before. */
    fun params(photos: List<Photo>, layout: Layout, frame: Frame, captions: Boolean, grayscale: Boolean, encode: (ByteArray) -> String): JSONObject {
        val pictures = JSONArray()
        for (photo in photos) pictures.put(JSONObject().put("name", photo.name).put("data", encode(photo.jpeg)))
        return JSONObject().put("pictures", pictures).put("layout", layout.token)
            .put("frame", (if (offersFrame(layout)) frame else Frame.NONE).token).put("captions", captions).put("grayscale", grayscale)
    }

    /** A picked photo's name in the album: its file name with a `.jpg` ending, or "Photo N". */
    fun name(display: String?, index: Int): String {
        val base = display?.substringBeforeLast('.')?.trim().orEmpty().ifEmpty { "Photo ${index + 1}" } // l10n-ok: the picture's name in the document
        return "$base.jpg"
    }
}
