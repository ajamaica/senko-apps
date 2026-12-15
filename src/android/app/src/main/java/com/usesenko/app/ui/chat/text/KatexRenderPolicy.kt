package com.usesenko.app.ui.chat.text

import kotlin.math.sqrt

/**
 * The decisions behind the offscreen KaTeX renderer, kept apart from its WebView: how a request is
 * keyed and encoded, how big a snapshot may get, and how much bitmap memory the cache may hold.
 */
internal object KatexRenderPolicy {

    const val DEFAULT_FONT_SIZE_PX = 17
    const val RENDER_TIMEOUT_MS = 4_000L

    /**
     * Layout viewport of the offscreen WebView in physical pixels: wide enough (about 3,100 CSS px on a
     * 2.6x screen) that KaTeX lays out a wide display formula without clipping it.
     */
    const val LAYOUT_PIXELS = 8192

    /** Snapshot ceilings ([GH#206]): an edge of 2048 px and 4 million pixels (~16 MB at ARGB_8888). */
    const val MAX_BITMAP_EDGE_PX = 2048
    const val MAX_BITMAP_PIXELS = 4_000_000

    /** One cached formula per (mode, theme, size, source). */
    fun cacheKey(latex: String, displayMode: Boolean, isDark: Boolean, fontSizePx: Int): String =
        "${if (displayMode) 'D' else 'I'}:${if (isDark) 'k' else 'l'}:$fontSizePx:$latex"

    /** The page's `renderMath(latex, displayMode, fontSizePx, isDark)` call, with the latex single-quoted. */
    fun renderCall(latex: String, displayMode: Boolean, fontSizePx: Int, isDark: Boolean): String =
        "renderMath('${quoteForJs(latex)}', $displayMode, $fontSizePx, $isDark)"

    /** Escapes for a single-quoted JS string; carriage returns are dropped. */
    fun quoteForJs(s: String): String = buildString(s.length + 8) {
        for (c in s) when (c) {
            '\\' -> append("\\\\")
            '\'' -> append("\\'")
            '\n' -> append("\\n")
            '\r' -> Unit
            else -> append(c)
        }
    }

    /** What KaTeX reported back: a usable measurement, or a failure to log. */
    fun isUsable(widthCss: Int, heightCss: Int, error: String): Boolean = error.isEmpty() && widthCss > 0 && heightCss > 0

    /** A snapshot's bitmap size and the canvas scale that fits the formula into it. */
    data class Snapshot(val rawWidth: Int, val rawHeight: Int, val width: Int, val height: Int, val scale: Float)

    /**
     * Bitmap size for a formula KaTeX measured at [widthCss] x [heightCss] CSS px on a [density] screen.
     * Over a ceiling the whole formula is scaled down (never clipped); the caller keeps laying it out at
     * its CSS size, so only sharpness changes.
     */
    fun snapshot(widthCss: Int, heightCss: Int, density: Float): Snapshot {
        val rawW = (widthCss * density).toInt().coerceAtLeast(1)
        val rawH = (heightCss * density).toInt().coerceAtLeast(1)
        val edge = minOf(1f, MAX_BITMAP_EDGE_PX.toFloat() / rawW, MAX_BITMAP_EDGE_PX.toFloat() / rawH)
        val pixels = rawW.toLong() * rawH
        val area = if (pixels > MAX_BITMAP_PIXELS) sqrt(MAX_BITMAP_PIXELS.toDouble() / (rawW.toDouble() * rawH)).toFloat() else 1f
        val scale = minOf(edge, area)
        return Snapshot(rawW, rawH, (rawW * scale).toInt().coerceAtLeast(1), (rawH * scale).toInt().coerceAtLeast(1), scale)
    }

    /**
     * Bitmap byte budget of the formula cache: an eighth of the app's Java heap limit, between 8 and
     * 32 MB. The heap limit only stands in for "how big a device is this"; the pixels are native.
     */
    fun cacheBudgetBytes(maxHeapBytes: Long): Int = (maxHeapBytes / 8).coerceIn(8L * 1024 * 1024, 32L * 1024 * 1024).toInt()

    /** CSS px for KaTeX so formulas match [fontSizeSp] text at the system [fontScale] (1 CSS px = 1 dp). */
    fun cssFontPx(fontSizeSp: Float, fontScale: Float): Int = (fontSizeSp * fontScale).toInt().coerceAtLeast(12)

    /** Shrink factor that fits a natural size into a slot; 1 when it already fits. */
    fun fitScale(naturalW: Float, naturalH: Float, maxW: Float, maxH: Float): Float =
        minOf(1f, if (naturalW > maxW) maxW / naturalW else 1f, if (naturalH > maxH) maxH / naturalH else 1f)
}
