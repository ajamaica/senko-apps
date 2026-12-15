package com.usesenko.app.office.sheets

import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow

/**
 * The grid's cell colours in light or dark mode (the same rule as iOS's SheetPalette). Light mode draws
 * the file as it is, on white. Dark mode:
 * 1. a cell with no fill draws on the dark sheet [surface] (Senko's dark surface token), with gridlines in
 *    the dark [line] token;
 * 2. automatic text on it is the dark theme's [ink] (light);
 * 3. explicit text on it keeps its hue, lightened in HSL until it has 3:1 contrast with the surface; pure
 *    black becomes [ink];
 * 4. explicit fills stay exactly as the file has them, and text on a fill keeps its file colour (automatic
 *    text there stays black, as in light mode);
 * 5. borders of a cell with no fill: automatic and black ones are [ink] at reduced alpha, coloured ones get
 *    the 3:1 lightening; a border next to a filled cell stays as it is.
 * The selection's ember is not a cell colour and never changes. Colours are opaque ARGB ints. No Android
 * types (JVM tests).
 */
class SheetPalette(val dark: Boolean, val surface: Int, val ink: Int, val line: Int) {
    /** Where a cell with no fill draws. */
    val background: Int get() = if (dark) surface else WHITE

    val gridline: Int get() = if (dark) line else LIGHT_GRIDLINE

    /** A cell's background: its [fill] exactly, or the sheet's. */
    fun background(fill: Int?): Int = fill ?: background

    /** Text in [explicit] colour (null: automatic) on a cell with or without a fill. */
    fun text(explicit: Int?, filled: Boolean): Int = when {
        !dark || filled -> explicit ?: BLACK
        explicit == null || opaque(explicit) == BLACK -> ink
        else -> readable(explicit)
    }

    /** A border side in [explicit] colour (null: automatic); [nextToFill]: this cell or the one across the side is filled. */
    fun border(explicit: Int?, nextToFill: Boolean): Int = when {
        !dark || nextToFill -> explicit ?: BLACK
        explicit == null || opaque(explicit) == BLACK -> (ink and 0x00FFFFFF) or (BORDER_ALPHA shl 24)
        else -> readable(explicit)
    }

    /** [color] with its hue and saturation, lightened until it has [MIN_CONTRAST] against [surface]. */
    fun readable(color: Int): Int {
        if (contrast(color, surface) >= MIN_CONTRAST) return opaque(color)
        val (h, s, l) = hsl(color)
        var lightness = l
        while (lightness < 1.0) {
            lightness = min(1.0, lightness + 0.01)
            val candidate = fromHsl(h, s, lightness)
            if (contrast(candidate, surface) >= MIN_CONTRAST) return candidate
        }
        return WHITE
    }

    companion object {
        const val MIN_CONTRAST = 3.0
        const val WHITE = 0xFFFFFFFF.toInt()
        const val BLACK = 0xFF000000.toInt()
        const val LIGHT_GRIDLINE = 0xFFE2E2E2.toInt()

        /** Automatic and black borders on the dark sheet: ink at 60%. */
        const val BORDER_ALPHA = 0x99

        private fun opaque(color: Int) = color or (0xFF shl 24)

        /** WCAG relative luminance of an ARGB colour (alpha ignored). */
        fun luminance(color: Int): Double {
            fun channel(v: Int): Double {
                val c = v / 255.0
                return if (c <= 0.03928) c / 12.92 else ((c + 0.055) / 1.055).pow(2.4)
            }
            return 0.2126 * channel(color shr 16 and 0xFF) + 0.7152 * channel(color shr 8 and 0xFF) + 0.0722 * channel(color and 0xFF)
        }

        /** WCAG contrast ratio, 1 to 21. */
        fun contrast(a: Int, b: Int): Double {
            val la = luminance(a)
            val lb = luminance(b)
            return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
        }

        /** Hue (0–360), saturation and lightness (0–1). */
        fun hsl(color: Int): Triple<Double, Double, Double> {
            val r = (color shr 16 and 0xFF) / 255.0
            val g = (color shr 8 and 0xFF) / 255.0
            val b = (color and 0xFF) / 255.0
            val hi = max(r, max(g, b))
            val lo = min(r, min(g, b))
            val l = (hi + lo) / 2
            if (hi == lo) return Triple(0.0, 0.0, l)
            val d = hi - lo
            val s = if (l > 0.5) d / (2 - hi - lo) else d / (hi + lo)
            val h = when (hi) {
                r -> ((g - b) / d + (if (g < b) 6 else 0)) * 60
                g -> ((b - r) / d + 2) * 60
                else -> ((r - g) / d + 4) * 60
            }
            return Triple(h, s, l)
        }

        fun fromHsl(h: Double, s: Double, l: Double): Int {
            if (s == 0.0) {
                val v = Math.round(l * 255).toInt()
                return (0xFF shl 24) or (v shl 16) or (v shl 8) or v
            }
            val q = if (l < 0.5) l * (1 + s) else l + s - l * s
            val p = 2 * l - q
            fun hue(tIn: Double): Double {
                var t = tIn
                if (t < 0) t += 1
                if (t > 1) t -= 1
                return when {
                    t < 1.0 / 6 -> p + (q - p) * 6 * t
                    t < 1.0 / 2 -> q
                    t < 2.0 / 3 -> p + (q - p) * (2.0 / 3 - t) * 6
                    else -> p
                }
            }
            val hk = h / 360
            val r = Math.round(hue(hk + 1.0 / 3) * 255).toInt()
            val g = Math.round(hue(hk) * 255).toInt()
            val b = Math.round(hue(hk - 1.0 / 3) * 255).toInt()
            return (0xFF shl 24) or (r shl 16) or (g shl 8) or b
        }
    }
}
