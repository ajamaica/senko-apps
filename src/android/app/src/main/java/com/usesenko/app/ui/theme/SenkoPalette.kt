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
