package com.usesenko.app.ui.theme

import androidx.compose.runtime.Composable
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.usesenko.app.R
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily

/**
 * The app's own text size (Settings › Appearance, 0.88 to 1.21), provided by [SenkoTheme] from its `fontScale`. The
 * system font scale applies on top through `sp`, as everywhere else.
 */
val LocalSenkoTextScale = staticCompositionLocalOf { 1f }

/**
 * Manrope, the identity face of every type role. It lives here, beside [SenkoType.Base], and not in SenkoTheme.kt:
 * the Material typography there is built from [SenkoType.Base], so a font declared there made the two files'
 * static initialisers depend on each other, and a component drawn before any [SenkoTheme] (a test's bare
 * setContent) read the type roles as null.
 */
internal val IdentityFont = FontFamily(
    Font(R.font.manrope_regular, FontWeight.Normal),
    Font(R.font.manrope_medium, FontWeight.Medium),
    Font(R.font.manrope_bold, FontWeight.Bold),
)

/**
 * Senko Style 1.0 type roles in Manrope at the token sizes, scaled by [LocalSenkoTextScale] like
 * `MaterialTheme.typography`. `MaterialTheme.typography` (ThemeTypography) is built from these sizes through the role
 * map in `docs/design/senko-style.md`. [Base] holds the unscaled styles, tested against `src/shared/style/tokens.json`.
 */
object SenkoType {
    /**
     * The fit floor: the smallest size `SenkoFitText` shrinks a one-line value to (9 sp, the narrowest Videos bar still
     * shows the whole timecode). Only for `SenkoFitText` and the layout rules that size room for it; not a text role.
     */
    val fitFloor = 9.sp

    /**
     * The dial readout's floor: the smallest `SenkoAdjustRuler`'s readout shrinks to, `micro` at 0.6 (6.6 sp at text
     * size 1, following the in-app text size). Only for that readout; not a text role.
     */
    val readoutFloor: androidx.compose.ui.unit.TextUnit @Composable @ReadOnlyComposable get() = micro.fontSize * 0.6f

    /** The roles at text size 1. */
    object Base {
        val display = TextStyle(fontFamily = IdentityFont, fontWeight = FontWeight.Medium, fontSize = 28.sp)
        val title = TextStyle(fontFamily = IdentityFont, fontWeight = FontWeight.Medium, fontSize = 22.sp)
        val headline = TextStyle(fontFamily = IdentityFont, fontWeight = FontWeight.Medium, fontSize = 17.sp)
        /** Headline's plain form: 17 regular, for running text at the old body size. Headings keep [headline]. */
        val headlinePlain = headline.copy(fontWeight = FontWeight.Normal)
        val body = TextStyle(fontFamily = IdentityFont, fontWeight = FontWeight.Normal, fontSize = 15.sp)
        val footnote = TextStyle(fontFamily = IdentityFont, fontWeight = FontWeight.Normal, fontSize = 13.sp)
        val caption = TextStyle(fontFamily = IdentityFont, fontWeight = FontWeight.Normal, fontSize = 12.sp)
        val micro = TextStyle(fontFamily = IdentityFont, fontWeight = FontWeight.Medium, fontSize = 11.sp)
    }

    val display: TextStyle @Composable @ReadOnlyComposable get() = scaled(Base.display)
    val title: TextStyle @Composable @ReadOnlyComposable get() = scaled(Base.title)
    val headline: TextStyle @Composable @ReadOnlyComposable get() = scaled(Base.headline)
    val headlinePlain: TextStyle @Composable @ReadOnlyComposable get() = scaled(Base.headlinePlain)
    val body: TextStyle @Composable @ReadOnlyComposable get() = scaled(Base.body)
    val footnote: TextStyle @Composable @ReadOnlyComposable get() = scaled(Base.footnote)
    val caption: TextStyle @Composable @ReadOnlyComposable get() = scaled(Base.caption)
    val micro: TextStyle @Composable @ReadOnlyComposable get() = scaled(Base.micro)

    /** The medium form of body, footnote and caption, for emphasis and labels. */
    fun emphasis(style: TextStyle): TextStyle = style.copy(fontWeight = FontWeight.Medium)

    @Composable
    @ReadOnlyComposable
    private fun scaled(style: TextStyle): TextStyle {
        val scale = LocalSenkoTextScale.current
        return if (scale == 1f) style else style.copy(fontSize = style.fontSize * scale)
    }
}

object SenkoSpace {
    val s0 = 0.dp
    val s2 = 2.dp
    val s4 = 4.dp
    val s6 = 6.dp
    val s8 = 8.dp
    val s10 = 10.dp
    val s12 = 12.dp
    val s14 = 14.dp
    val s16 = 16.dp
    val s18 = 18.dp
    val s20 = 20.dp
    val s24 = 24.dp
    val s32 = 32.dp
}

/** Capsule and circle are shapes (`CircleShape`, `RoundedCornerShape(50)`), not numbers. */
object SenkoRadius {
    val none = 0.dp
    val xs = 4.dp
    val sm = 8.dp
    val md = 12.dp
    val lg = 18.dp
    val xl = 24.dp
    val sheet = 28.dp
    /** Android-only: the Settings group corner. */
    val settingsGroup = 17.dp
}

object SenkoBorder {
    val hairline = 0.5.dp
    val regular = 1.dp
    val strong = 2.dp
}

/** Opacities, as alpha fractions. */
object SenkoOpacity {
    /** A disabled control or row. */
    const val disabled = 0.4f
    /** A pressed filled control (iOS; Android presses show a ripple). */
    const val pressed = 0.85f
    /** A badge's tone fill behind its tone-coloured text. */
    const val toneFill = 0.15f
    /** The ember tint behind a banner. */
    const val bannerTint = 0.08f
}

/** `rail` (20) is iOS-only and has no Android constant. */
object SenkoIconSize {
    val small = 12.dp
    val inline = 16.dp
    val control = 18.dp
    val large = 24.dp
    val display = 32.dp
    val hero = 48.dp

    /** Every icon token, smallest first: the only sizes a component's icon-size parameter accepts. */
    val all: List<androidx.compose.ui.unit.Dp> get() = listOf(small, inline, control, large, display, hero)

    /** [size] when it is an icon token; any other size is refused (a component's icon-size parameter). */
    fun requireToken(size: androidx.compose.ui.unit.Dp): androidx.compose.ui.unit.Dp {
        require(size in all) { "$size is not an icon token (SenkoIconSize)" }
        return size
    }
}

/** Elevation in dp. */
object SenkoElevation {
    val raised = 3.dp
    val dialog = 6.dp
    val popup = 8.dp
    val menu = 12.dp
    const val menuShadowAlpha = 0.35f
}

object SenkoControl {
    object Action {
        val height = 48.dp
        val compactHeight = 40.dp
        val paddingHorizontal = 20.dp
        val border = 1.dp
    }

    object Circle {
        val diameter = 40.dp
        val glyph = 18.dp
    }

    object Field {
        val height = 48.dp
        val radius = 12.dp
        val paddingHorizontal = 14.dp
        val borderWidth = 1.dp
        val borderWidthFocused = 2.dp
        val labelGap = 8.dp
    }

    object ModeControl {
        val height = 58.dp
        val radius = 24.dp
        val pillRadius = 18.dp
    }

    object Slider {
        val touchHeight = 48.dp
        val drawnTrack = 4.dp
    }

    object Spinner {
        val regular = 20.dp
        val small = 16.dp
        val stroke = 2.dp
    }

    val hitArea = 48.dp
    val progressBarHeight = 4.dp
    /** Android-only value: the iOS Settings row is 48. */
    val settingsRowHeight = 60.dp
}
