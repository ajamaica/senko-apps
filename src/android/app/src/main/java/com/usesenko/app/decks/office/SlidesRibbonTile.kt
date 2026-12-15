package com.usesenko.app.decks.office

import com.usesenko.app.ui.theme.SenkoRadius

import androidx.annotation.StringRes
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.intl.LocaleList
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.Hyphens
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.unit.em
import com.usesenko.app.office.editor.LocalOfficeFormatPalette
import com.usesenko.app.office.editor.hand
import java.text.BreakIterator
import java.util.Locale
import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.min

/**
 * A labelled ribbon tile's caption (S4 Task 9; lessons (a) and (b) of iOS Task 8): kept [INSET] inside its tile so
 * neighbouring captions never read as one line, broken only where a line may break (UAX #14, so Japanese between
 * characters and never inside a Russian or German word), and sized so it always fits under the icon, two lines at most.
 * Width is the lever, not size: a word wider than the inset line takes the tile's inner width ([TIGHT_INSET], the shared
 * TableButton's), and one wider still widens the tile itself, up to [MAX_TILE] (the row moves what then no longer fits
 * into More). Only a word wider than that, or a caption that would need a third line, costs font size, never under
 * [MIN_FONT]; past that it hyphenates. The font also stops growing where two lines fill the room, so the largest text
 * sizes never spill out of the fixed row. Pure; SlidesCaptionTest pins it.
 */
internal object SlidesCaption {
    /** dp either side of the caption, when its words allow. */
    const val INSET = 6.0
    /** dp either side when a long word needs the room. */
    const val TIGHT_INSET = 2.0
    /** The caption's size at font scale 1, in sp. */
    const val FONT = 10.0
    /** Line height over font size. */
    const val LINE = 1.2
    /** The smallest font a caption is set in, in dp. */
    const val MIN_FONT = 9.0
    /** The widest a labelled tile grows for a long word, in dp. */
    const val MAX_TILE = 96.0
    const val MAX_LINES = 2
    /** The tile's padding above the icon and below the caption, and the icon, in dp. */
    const val PAD = 4.0
    const val ICON = 20.0

    /** The ribbon's tool row height, in dp: it grows at large text, so two-line captions keep their room. */
    fun rowHeight(fontScale: Float): Double = if (fontScale > 1.1f) 64.0 else 56.0

    /** The room under the icon in a tile [height] dp tall, less 1 dp for the pixels the padding and icon round to. */
    fun room(height: Double): Double = height - 2 * PAD - ICON - 1

    /** The caption's font in dp, the tile's width and the caption's line width in dp, and whether it may hyphenate. */
    data class Fit(val font: Double, val tile: Double, val width: Double, val hyphenate: Boolean)

    /**
     * The fit for a caption whose size at the user's font scale is [start] dp (FONT sp, converted with the display's
     * own, nonlinear, font scaling), [room] dp tall: [widest] is the widest unbreakable piece of the caption at a font
     * (dp), [lines] the lines it takes at a font in a width (dp), and [height] their height in dp (the text style's font
     * padding included).
     */
    fun fit(
        start: Double, room: Double, widest: (Double) -> Double, lines: (Double, Double) -> Int,
        height: (Double, Double) -> Double = { font, width -> lines(font, width) * font * LINE },
    ): Fit {
        var font = min(start, room / (MAX_LINES * LINE))
        while (true) {
            val word = ceil(widest(font))
            val tile = (word + 2 * TIGHT_INSET).coerceIn(SlideRibbon.LABELLED, MAX_TILE)
            val width = min(tile - 2 * TIGHT_INSET, max(tile - 2 * INSET, word))
            if (word <= width && lines(font, width) <= MAX_LINES && height(font, width) <= room) return Fit(font, tile, width, hyphenate = false)
            if (font - 0.5 < MIN_FONT) return Fit(font, tile, tile - 2 * TIGHT_INSET, hyphenate = true)
            font -= 0.5
        }
    }

    /** What a caption's fit depends on: its words, language, the display's density and font scale, and the text style. */
    data class Key(val text: String, val locale: String, val density: Float, val fontScale: Float, val style: Int)

    /** The fits measured so far, shared by every tile (S4 critique #21: a row no longer re-measures per tile on each tab or language change). */
    private val fits = object : LinkedHashMap<Key, Fit>(64, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<Key, Fit>?): Boolean = size > CACHE_SIZE
    }
    const val CACHE_SIZE = 512

    /** [key]'s fit, measured by [measure] only the first time (UI thread only, as composition is). */
    fun cachedFit(key: Key, measure: () -> Fit): Fit = fits.getOrPut(key, measure)

    internal fun clearCache() = fits.clear()

    /**
     * [text]'s pieces between its line-break opportunities, trailing spaces dropped. A hard hyphen inside a word
     * ("Arrière-plan") joins its halves: Android's line breaker does not break there with hyphenation off.
     */
    fun pieces(text: String, locale: Locale): List<String> {
        val breaks = BreakIterator.getLineInstance(locale).apply { setText(text) }
        val out = mutableListOf<String>()
        var joined = false
        var start = breaks.first()
        var end = breaks.next()
        while (end != BreakIterator.DONE) {
            val raw = text.substring(start, end)
            val piece = raw.trimEnd()
            if (piece.isNotEmpty()) { if (joined) out[out.lastIndex] += piece else out += piece }
            joined = raw.endsWith("-")
            start = end
            end = breaks.next()
        }
        return out
    }
}

/**
 * A labelled ribbon tool (72 dp, wider for a long word): its icon over its short [label], with its full [description]
 * spoken. Slides' own copy of the shared TableButton (office/editor/OfficeFormatControls.kt): the same semantics
 * (merged, spoken description, Button role, clickable, hand pointer) and look, so keep the two in step. Slides has its
 * own because its captions need [SlidesCaption]'s fit (no break inside a word, room for long Russian, Polish or French
 * words, nothing clipped at the largest text), and the shared kit must not change Docs' or Sheets' behaviour (S4 global
 * constraints); whether Docs and Sheets want the same fit is a follow-up. The tile is the row's height, the icon fixed dp.
 */
@Composable
internal fun SlidesRibbonTile(
    icon: ImageVector, @StringRes label: Int, @StringRes description: Int, tag: String, enabled: Boolean, modifier: Modifier,
    onClick: () -> Unit,
) {
    val palette = LocalOfficeFormatPalette.current
    val spoken = stringResource(description)
    val text = stringResource(label)
    val density = LocalDensity.current
    val locales = LocalConfiguration.current.locales
    val locale = if (locales.isEmpty) Locale.getDefault() else locales[0]
    val height = SlidesCaption.rowHeight(density.fontScale)
    val measurer = rememberTextMeasurer()
    val base = LocalTextStyle.current
    // Sizes in dp: inside the caption the font scale is 1, as [SlidesCaption.fit] already applied the user's.
    val flat = Density(density.density, 1f)
    fun style(font: Double, hyphens: Hyphens = Hyphens.None) = base.merge(
        TextStyle(fontSize = font.sp, lineHeight = SlidesCaption.LINE.em, fontWeight = FontWeight.Medium,
            textAlign = TextAlign.Center, hyphens = hyphens, localeList = LocaleList(locale.toLanguageTag())),
    )
    val fit = remember(text, locale, density, base) { SlidesCaption.cachedFit(SlidesCaption.Key(text, locale.toLanguageTag(), density.density, density.fontScale, base.hashCode())) {
        val pieces = SlidesCaption.pieces(text, locale)
        fun px(dp: Double) = (dp * density.density).toInt()
        // The display's own sp to dp (nonlinear above 1.0 on Android 14+), not FONT × fontScale.
        val start = with(density) { SlidesCaption.FONT.sp.toDp().value.toDouble() }
        SlidesCaption.fit(
            start, SlidesCaption.room(height),
            widest = { font -> pieces.maxOfOrNull { measurer.measure(it, style(font), softWrap = false, maxLines = 1, density = flat).size.width.toDouble() }?.div(density.density) ?: 0.0 },
            lines = { font, width -> measurer.measure(text, style(font), constraints = Constraints(maxWidth = px(width)), density = flat).lineCount },
            height = { font, width -> measurer.measure(text, style(font), constraints = Constraints(maxWidth = px(width)), density = flat).size.height / density.density.toDouble() },
        )
    } }
    val ink = if (enabled) palette.ink else palette.secondary.copy(alpha = 0.5f)
    Column(
        Modifier.width(fit.tile.dp).then(modifier).height(height.dp).clip(RoundedCornerShape(SenkoRadius.sm)).clickable(enabled = enabled, onClick = onClick).hand()
            .semantics(mergeDescendants = true) { contentDescription = spoken; role = Role.Button }
            .padding(vertical = SlidesCaption.PAD.dp).testTag(tag),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Top,
    ) {
        Icon(icon, null, tint = ink, modifier = Modifier.size(SlidesCaption.ICON.dp))
        CompositionLocalProvider(LocalDensity provides flat) {
            Text(text, Modifier.width(fit.width.dp), color = ink, maxLines = SlidesCaption.MAX_LINES,
                style = style(fit.font, if (fit.hyphenate) Hyphens.Auto else Hyphens.None))
        }
    }
}
