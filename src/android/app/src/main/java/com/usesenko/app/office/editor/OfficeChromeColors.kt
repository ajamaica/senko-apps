package com.usesenko.app.office.editor

import android.graphics.Typeface
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import java.util.Locale

/**
 * Whether the Docs editor's chrome (bars, ribbon, sheets, fields; not the page) is dark: the editor follows the
 * system's dark mode, and WordCraft draws the page dark. iOS: OfficeChrome.chrome*.
 */
val LocalOfficeChromeDark = staticCompositionLocalOf { false }

/**
 * The chrome's colours, the Style 1.0 roles of the app theme (light or dark as the editor's `SenkoTheme`): bars are
 * `surface`, fields and tiles `raised`, the gutter around the page `paper`, rules `line`, the active accent `ember`.
 */
object OfficeChrome {
    val bar: Color @Composable @ReadOnlyComposable get() = MaterialTheme.colorScheme.surfaceContainer
    /**
     * The bars over the page (the Docs editor is edge to edge): the bar colour, translucent enough for the page to show
     * through as it scrolls under them, opaque enough for their controls to stay readable over text. iOS: chromeBarMaterial.
     */
    val barOverPage: Color @Composable @ReadOnlyComposable get() = bar.copy(alpha = BAR_OVER_PAGE_ALPHA)
    const val BAR_OVER_PAGE_ALPHA = 0.9f
    val ink: Color @Composable @ReadOnlyComposable get() = MaterialTheme.colorScheme.onSurface
    val field: Color @Composable @ReadOnlyComposable get() = MaterialTheme.colorScheme.surfaceContainerHigh
    val secondary: Color @Composable @ReadOnlyComposable get() = MaterialTheme.colorScheme.onSurfaceVariant
    val gutter: Color @Composable @ReadOnlyComposable get() = MaterialTheme.colorScheme.background
    val rule: Color @Composable @ReadOnlyComposable get() = MaterialTheme.colorScheme.outlineVariant
    /** Ember: the theme's, lighter on dark so an active control stays readable. */
    val accent: Color @Composable @ReadOnlyComposable get() = MaterialTheme.colorScheme.primary

    /** A larger tile (a style in the gallery). */
    val tile: Color @Composable @ReadOnlyComposable get() = MaterialTheme.colorScheme.surfaceContainerHigh

    /**
     * A document colour shown in the chrome (the styles gallery's samples): as it is in light mode; in dark mode with
     * its lightness inverted and its hue kept, as WordCraft draws a dark page (`view.darkMode`). iOS: chromeSample.
     */
    @Composable @ReadOnlyComposable
    fun sample(argb: Int): Color {
        val color = Color(argb)
        if (!LocalOfficeChromeDark.current) return color
        val lightness = (maxOf(color.red, color.green, color.blue) + minOf(color.red, color.green, color.blue)) / 2
        val shift = (1 - lightness) - lightness
        return Color((color.red + shift).coerceIn(0f, 1f), (color.green + shift).coerceIn(0f, 1f), (color.blue + shift).coerceIn(0f, 1f), color.alpha)
    }
}

/**
 * What the chrome shows of a document's formatting: the gallery styles' built-in looks (the Styles gallery's samples),
 * the font menu's faces and the colour and highlight swatches. WordCraft draws the page
 * itself; nothing here reads or draws the document. iOS: OfficeChrome's look, font, color and highlights.
 */
object OfficeLooks {
    /** Word's point sizes read small on a phone. */
    const val SCALE = 1.35f
    const val INK = 0xFF000000.toInt()
    const val PAGE = 0xFFFFFFFF.toInt()

    data class Look(
        val points: Float = 11f,
        val bold: Boolean = false,
        val italic: Boolean = false,
        val color: Int = INK,
        val spaceBefore: Float = 0f,
        val spaceAfter: Float = 6f,
    )

    /** The built-in look of a paragraph style. */
    fun look(style: String?): Look = when (style) {
        "Title" -> Look(points = 26f, color = 0xFF0D1A33.toInt(), spaceAfter = 8f)
        "Subtitle" -> Look(points = 15f, color = 0xFF595959.toInt(), spaceAfter = 8f)
        "Heading1" -> Look(points = 20f, bold = true, color = 0xFF0F4761.toInt(), spaceBefore = 12f, spaceAfter = 4f)
        "Heading2" -> Look(points = 16f, bold = true, color = 0xFF0F4761.toInt(), spaceBefore = 10f, spaceAfter = 4f)
        "Heading3" -> Look(points = 14f, bold = true, spaceBefore = 8f, spaceAfter = 4f)
        "Quote" -> Look(italic = true, color = 0xFF404040.toInt())
        else -> Look()
    }

    /** "FF0000" → red; "auto" and malformed values → null (the style's color). */
    fun color(hex: String): Int? =
        if (hex.length == 6) hex.toLongOrNull(16)?.let { (0xFF000000 or it).toInt() } else null

    /** Word's named highlight colours, as the Highlight menu offers them. */
    val HIGHLIGHTS: Map<String, Int> = mapOf(
        "yellow" to 0xFFFFFF00.toInt(), "green" to 0xFF00FF00.toInt(), "cyan" to 0xFF00FFFF.toInt(),
        "magenta" to 0xFFFF00FF.toInt(), "blue" to 0xFF0000FF.toInt(), "red" to 0xFFFF0000.toInt(),
        "darkBlue" to 0xFF00008C.toInt(), "darkCyan" to 0xFF008C8C.toInt(), "darkGreen" to 0xFF008000.toInt(),
        "darkMagenta" to 0xFF800080.toInt(), "darkRed" to 0xFF8C0000.toInt(), "darkYellow" to 0xFF808000.toInt(),
        "darkGray" to 0xFF808080.toInt(), "lightGray" to 0xFFBFBFBF.toInt(), "black" to 0xFF000000.toInt(),
        "white" to 0xFFFFFFFF.toInt(),
    )

    /**
     * The typeface the font menu shows a Word font name in, in [style] (Typeface.BOLD, …): the system's family of that
     * name (looked up lowercase, as Android names them), else its kind's ([fallback]). Null is the default face.
     */
    fun typeface(font: String?, style: Int): Typeface {
        val default = Typeface.create(Typeface.DEFAULT, style)
        if (font.isNullOrBlank()) return default
        val named = Typeface.create(systemName(font), style)
        // An unknown family name gives back the default face itself.
        if (named != default) return named
        return Typeface.create(fallback(font), style)
    }

    /** The name to look up first: Android's font families are lowercase. */
    fun systemName(name: String): String = name.trim().lowercase(Locale.ROOT)

    /** The generic family for [name]: "serif", "monospace" or "sans-serif". */
    fun fallback(name: String): String {
        val key = systemName(name)
        return when {
            MONOSPACE.any { it in key } -> "monospace"
            "sans" in key -> "sans-serif"
            SERIF.any { it in key } -> "serif"
            else -> "sans-serif"
        }
    }

    private val MONOSPACE = listOf("courier", "mono", "consolas", "menlo", "lucida console", "monaco", "typewriter")
    private val SERIF = listOf("serif", "times", "georgia", "cambria", "garamond", "palatino", "baskerville",
        "book antiqua", "bookman", "constantia", "didot", "bodoni", "century", "minion", "charter", "hoefler", "rockwell")

    /** A picture inserted from the Insert tab is at most this wide (6.5 inches, a letter page's text column), in points. */
    const val MAX_PICTURE_WIDTH = 468.0

    /** The width a new picture takes, in points: its pixels at 96 dpi, fitted to [MAX_PICTURE_WIDTH]. */
    fun pictureWidth(pixelWidth: Int): Double = minOf(MAX_PICTURE_WIDTH, maxOf(1, pixelWidth) * 0.75)
}
