package com.usesenko.app.ui.theme

import androidx.compose.runtime.compositionLocalOf
import androidx.compose.ui.graphics.Color

/**
 * Senko Style 1.0 colours that Material has no role for. Material roles (paper, surface, ink, ember...)
 * come from `MaterialTheme.colorScheme`; these use the shared token names. Values are tested against
 * `src/shared/style/tokens.json`.
 */
data class SenkoPalette(
    val success: Color, val warning: Color,
    val sage: Color, val lilac: Color, val peach: Color, val sand: Color, val promo: Color,
    val scrim: Color, val overlay: Color, val onOverlay: Color, val thumb: Color, val shadow: Color,
)

val SenkoPaletteDay = SenkoPalette(
    success = Color(0xFF4C6B2F),
    warning = Color(0xFF8A5300),
    sage = Color(0xFFDCE3CA),
    lilac = Color(0xFFE5E2EE),
    peach = Color(0xFFE9D6C3),
    sand = Color(0xFFEEE4D8),
    promo = Color(0xFFF2E4D6),
    scrim = Color(0x1F000000),
    overlay = Color(0xB8000000),
    onOverlay = Color(0xFFFFFFFF),
    thumb = Color(0xFFFFFFFF),
    shadow = Color(0x1F000000),
)

val SenkoPaletteNight = SenkoPalette(
    success = Color(0xFFB5D194),
    warning = Color(0xFFE9C46F),
    sage = Color(0xFF353D2C),
    lilac = Color(0xFF383342),
    peach = Color(0xFF48372C),
    sand = Color(0xFF383229),
    promo = Color(0xFF292620),
    scrim = Color(0x1F000000),
    overlay = Color(0xB8000000),
    onOverlay = Color(0xFFFFFFFF),
    thumb = Color(0xFFFFFFFF),
    shadow = Color(0x40000000),
)

val LocalSenkoPalette = compositionLocalOf { SenkoPaletteDay }

/**
 * One appearance of a theme: the Style colour roles a theme replaces (`src/style/themes.json`), then the Material
 * roles no token names.
 */
internal data class ThemeTones(
    val paper: Color, val surface: Color, val raised: Color, val ink: Color, val secondary: Color,
    val ember: Color, val onEmber: Color, val line: Color,
    val sage: Color, val lilac: Color, val peach: Color, val sand: Color, val promo: Color,
    val primaryContainer: Color, val onPrimaryContainer: Color,
    val secondaryRole: Color, val onSecondary: Color, val secondaryContainer: Color, val onSecondaryContainer: Color,
    val tertiary: Color, val onTertiary: Color, val tertiaryContainer: Color, val onTertiaryContainer: Color,
)

private val BlossomDay = ThemeTones(
    paper = Color(0xFFFFF5F7), surface = Color(0xFFFFFFFF), raised = Color(0xFFFBE3EA), ink = Color(0xFF3A1F2B),
    secondary = Color(0xFF7D5567), ember = Color(0xFFC2185B), onEmber = Color(0xFFFFF7FA), line = Color(0xFFF3CFDA),
    sage = Color(0xFFE3EBDD), lilac = Color(0xFFEBDDF5), peach = Color(0xFFFFE0D2), sand = Color(0xFFF7E6EA),
    promo = Color(0xFFFCE9EE),
    primaryContainer = Color(0xFFFBD5E2), onPrimaryContainer = Color(0xFF5E0B2C),
    secondaryRole = Color(0xFF7D5567), onSecondary = Color(0xFFFFF7FA),
    secondaryContainer = Color(0xFFEBDDF5), onSecondaryContainer = Color(0xFF3A1F2B),
    tertiary = Color(0xFF8A5A44), onTertiary = Color(0xFFFFF7FA),
    tertiaryContainer = Color(0xFFFFE0D2), onTertiaryContainer = Color(0xFF3A1F2B),
)

private val BlossomNight = ThemeTones(
    paper = Color(0xFF24161D), surface = Color(0xFF2E1D26), raised = Color(0xFF3D2832), ink = Color(0xFFFBE9EF),
    secondary = Color(0xFFD3AEBD), ember = Color(0xFFFF9EC0), onEmber = Color(0xFF4A0F29), line = Color(0xFF573A47),
    sage = Color(0xFF2F3A30), lilac = Color(0xFF372A42), peach = Color(0xFF44302A), sand = Color(0xFF3A2A31),
    promo = Color(0xFF2E1D26),
    primaryContainer = Color(0xFF6B2744), onPrimaryContainer = Color(0xFFFFD9E5),
    secondaryRole = Color(0xFFD3AEBD), onSecondary = Color(0xFF3A1F2B),
    secondaryContainer = Color(0xFF372A42), onSecondaryContainer = Color(0xFFFBE9EF),
    tertiary = Color(0xFFE6BFA9), onTertiary = Color(0xFF44302A),
    tertiaryContainer = Color(0xFF44302A), onTertiaryContainer = Color(0xFFFBE9EF),
)

private val TerminalDay = ThemeTones(
    paper = Color(0xFFF3F5F2), surface = Color(0xFFFFFFFF), raised = Color(0xFFE4E9E4), ink = Color(0xFF16201B),
    secondary = Color(0xFF55645C), ember = Color(0xFF0B6B34), onEmber = Color(0xFFFFFFFF), line = Color(0xFFCDD6CF),
    sage = Color(0xFFDCE8DC), lilac = Color(0xFFE1E4EC), peach = Color(0xFFE9E4D6), sand = Color(0xFFE7EAE5),
    promo = Color(0xFFE4E9E4),
    primaryContainer = Color(0xFFCFEBD9), onPrimaryContainer = Color(0xFF07381C),
    secondaryRole = Color(0xFF55645C), onSecondary = Color(0xFFFFFFFF),
    secondaryContainer = Color(0xFFE4E9E4), onSecondaryContainer = Color(0xFF16201B),
    tertiary = Color(0xFF55645C), onTertiary = Color(0xFFFFFFFF),
    tertiaryContainer = Color(0xFFE4E9E4), onTertiaryContainer = Color(0xFF16201B),
)

private val TerminalNight = ThemeTones(
    paper = Color(0xFF0D1110), surface = Color(0xFF141A18), raised = Color(0xFF1D2623), ink = Color(0xFFDCE8E1),
    secondary = Color(0xFF8FA39A), ember = Color(0xFF4ADE80), onEmber = Color(0xFF05230F), line = Color(0xFF2A3632),
    sage = Color(0xFF1C2A22), lilac = Color(0xFF22262E), peach = Color(0xFF2A281E), sand = Color(0xFF1F2422),
    promo = Color(0xFF141A18),
    primaryContainer = Color(0xFF14432A), onPrimaryContainer = Color(0xFFC9F5D8),
    secondaryRole = Color(0xFF8FA39A), onSecondary = Color(0xFF0D1110),
    secondaryContainer = Color(0xFF1D2623), onSecondaryContainer = Color(0xFFDCE8E1),
    tertiary = Color(0xFF8FA39A), onTertiary = Color(0xFF0D1110),
    tertiaryContainer = Color(0xFF1D2623), onTertiaryContainer = Color(0xFFDCE8E1),
)

/** The tones of a theme that replaces colours; the Senko theme has none and keeps the token values. */
internal fun themeTones(theme: SenkoAppTheme, dark: Boolean): ThemeTones? = when (theme) {
    SenkoAppTheme.Senko -> null
    SenkoAppTheme.Blossom -> if (dark) BlossomNight else BlossomDay
    SenkoAppTheme.Terminal -> if (dark) TerminalNight else TerminalDay
}

private fun rgbOf(color: Color): Long {
    val argb = (color.red * 255f + 0.5f).toLong() shl 16 or
        ((color.green * 255f + 0.5f).toLong() shl 8) or
        (color.blue * 255f + 0.5f).toLong()
    return argb and 0xFFFFFF
}

/**
 * Light and dark RGB (no alpha) of every colour token, by token name: the Material-role ones read from
 * the schemes through the role map in the token file, the rest from the palettes. For the unit test. Lazy: reading
 * the schemes in this file's static initializer would loop with SenkoTheme.kt's (which reads the palettes) and see null.
 */
internal val StyleColorHex: Map<String, Pair<Long, Long>> by lazy {
    fun pair(day: Color, night: Color) = rgbOf(day) to rgbOf(night)
    mapOf(
        "paper" to pair(DayScheme.background, NightScheme.background),
        "surface" to pair(DayScheme.surfaceContainer, NightScheme.surfaceContainer),
        "raised" to pair(DayScheme.surfaceContainerHigh, NightScheme.surfaceContainerHigh),
        "ink" to pair(DayScheme.onSurface, NightScheme.onSurface),
        "secondary" to pair(DayScheme.onSurfaceVariant, NightScheme.onSurfaceVariant),
        "ember" to pair(DayScheme.primary, NightScheme.primary),
        "onEmber" to pair(DayScheme.onPrimary, NightScheme.onPrimary),
        "line" to pair(DayScheme.outlineVariant, NightScheme.outlineVariant),
        "error" to pair(DayScheme.error, NightScheme.error),
        "onError" to pair(DayScheme.onError, NightScheme.onError),
        "success" to pair(SenkoPaletteDay.success, SenkoPaletteNight.success),
        "warning" to pair(SenkoPaletteDay.warning, SenkoPaletteNight.warning),
        "sage" to pair(SenkoPaletteDay.sage, SenkoPaletteNight.sage),
        "lilac" to pair(SenkoPaletteDay.lilac, SenkoPaletteNight.lilac),
        "peach" to pair(SenkoPaletteDay.peach, SenkoPaletteNight.peach),
        "sand" to pair(SenkoPaletteDay.sand, SenkoPaletteNight.sand),
        "promo" to pair(SenkoPaletteDay.promo, SenkoPaletteNight.promo),
        "scrim" to pair(SenkoPaletteDay.scrim, SenkoPaletteNight.scrim),
        "overlay" to pair(SenkoPaletteDay.overlay, SenkoPaletteNight.overlay),
        "onOverlay" to pair(SenkoPaletteDay.onOverlay, SenkoPaletteNight.onOverlay),
        "thumb" to pair(SenkoPaletteDay.thumb, SenkoPaletteNight.thumb),
        "shadow" to pair(SenkoPaletteDay.shadow, SenkoPaletteNight.shadow),
    )
}
