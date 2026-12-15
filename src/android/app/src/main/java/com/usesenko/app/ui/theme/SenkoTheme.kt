package com.usesenko.app.ui.theme

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Shapes
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.sp
import com.usesenko.app.ui.settings.KEY_THEME_MODE
import com.usesenko.app.ui.settings.getAppearancePrefs

/** Supporting identity colors for surfaces outside the semantic chat roles. */
data class SenkoIdentityPalette(
    val sage: Color, val lilac: Color, val peach: Color, val sand: Color,
)

private val DayIdentity = SenkoPaletteDay.let { SenkoIdentityPalette(it.sage, it.lilac, it.peach, it.sand) }

private val NightIdentity = SenkoPaletteNight.let { SenkoIdentityPalette(it.sage, it.lilac, it.peach, it.sand) }

internal val DayScheme = lightColorScheme(
    background = Color(0xFFF7F3E9),
    onBackground = Color(0xFF332F27),
    onPrimary = Color(0xFFFFF8F0),
    onPrimaryContainer = Color(0xFF592910),
    onSecondary = Color(0xFFFFF8F0),
    onSecondaryContainer = Color(0xFF303522),
    onSurface = Color(0xFF332F27),
    onSurfaceVariant = Color(0xFF756A59),
    onTertiary = Color(0xFFFFF8F0),
    onTertiaryContainer = Color(0xFF34271E),
    outline = Color(0xFFDED5C4),
    outlineVariant = Color(0xFFDED5C4),
    primary = Color(0xFFAA421D),
    primaryContainer = Color(0xFFF5DDCB),
    secondary = Color(0xFF62674C),
    secondaryContainer = Color(0xFFE6E8D7),
    surface = Color(0xFFF7F3E9),
    surfaceContainer = Color(0xFFFFFCF6),
    surfaceContainerHigh = Color(0xFFEFE8DC),
    surfaceContainerHighest = Color(0xFFEFE8DC),
    surfaceContainerLow = Color(0xFFFFFCF6),
    surfaceContainerLowest = Color(0xFFF7F3E9),
    surfaceTint = Color(0xFFAA421D),
    surfaceVariant = Color(0xFFFFFCF6),
    tertiary = Color(0xFF775E4B),
    tertiaryContainer = Color(0xFFF0DFCC),
)

/** The dark scheme, also used directly by the always-dark Camera. */
internal val NightScheme = darkColorScheme(
    background = Color(0xFF201E1A),
    onBackground = Color(0xFFF2EADF),
    onPrimary = Color(0xFF412010),
    onPrimaryContainer = Color(0xFFFFDAC2),
    onSecondary = Color(0xFF303522),
    onSecondaryContainer = Color(0xFFE6E8D7),
    onSurface = Color(0xFFF2EADF),
    onSurfaceVariant = Color(0xFFC0B5A6),
    outline = Color(0xFF534A3F),
    outlineVariant = Color(0xFF534A3F),
    primary = Color(0xFFFFAB7D),
    primaryContainer = Color(0xFF663C26),
    secondary = Color(0xFFC7CBAA),
    secondaryContainer = Color(0xFF464A36),
    surface = Color(0xFF201E1A),
    surfaceContainer = Color(0xFF292620),
    surfaceContainerHigh = Color(0xFF35312A),
    surfaceContainerHighest = Color(0xFF35312A),
    surfaceContainerLow = Color(0xFF292620),
    surfaceContainerLowest = Color(0xFF201E1A),
    surfaceTint = Color(0xFFFFAB7D),
    surfaceVariant = Color(0xFF292620),
)

/** Material shapes on the Style 1.0 radius scale (`SenkoRadius`). */
internal val ThemeShapes = Shapes(
    extraSmall = RoundedCornerShape(SenkoRadius.xs),
    small = RoundedCornerShape(SenkoRadius.sm),
    medium = RoundedCornerShape(SenkoRadius.md),
    large = RoundedCornerShape(SenkoRadius.lg),
    extraLarge = RoundedCornerShape(SenkoRadius.xl),
)

/**
 * Material text styles on the Style 1.0 type scale (`SenkoType.Base`), in Manrope. Each style takes its role's size;
 * weight and letter spacing stay Material's, except the emphasis forms (`titleSmall`, `labelLarge`), which take the
 * role's medium weight. Line height keeps the style's earlier line-height-to-size ratio.
 */
internal val ThemeTypography: Typography = Typography().let { defaults ->
    fun role(style: TextStyle, current: TextStyle, emphasis: Boolean = false): TextStyle {
        val ratio = current.lineHeight.value / current.fontSize.value
        return current.copy(
            fontFamily = IdentityFont,
            fontSize = style.fontSize,
            lineHeight = (style.fontSize.value * ratio).sp,
            fontWeight = if (emphasis) SenkoType.emphasis(style).fontWeight else current.fontWeight,
        )
    }
    val type = SenkoType.Base
    defaults.copy(
        displayLarge = role(type.display, defaults.displayLarge),
        displayMedium = role(type.display, defaults.displayMedium),
        displaySmall = role(type.display, defaults.displaySmall),
        headlineLarge = role(type.display, defaults.headlineLarge),
        headlineMedium = role(type.title, defaults.headlineMedium),
        headlineSmall = role(type.title, defaults.headlineSmall),
        titleLarge = role(type.title, defaults.titleLarge),
        titleMedium = role(type.headline, defaults.titleMedium),
        titleSmall = role(type.body, defaults.titleSmall, emphasis = true),
        // Body line heights were 26 at 16 and 23 at 14 before 1.0; the ratios carry over to 15.
        bodyLarge = role(type.body, defaults.bodyLarge.copy(lineHeight = 26.sp)),
        bodyMedium = role(type.body, defaults.bodyMedium.copy(lineHeight = 23.sp)),
        bodySmall = role(type.footnote, defaults.bodySmall),
        labelLarge = role(type.body, defaults.labelLarge, emphasis = true),
        labelMedium = role(type.caption, defaults.labelMedium),
        labelSmall = role(type.micro, defaults.labelSmall),
    )
}

internal fun typographyAtScale(scale: Float): Typography {
    if (scale == 1f) return ThemeTypography
    fun sized(style: TextStyle) = style.copy(fontSize = style.fontSize * scale)
    return ThemeTypography.copy(
        displayLarge = sized(ThemeTypography.displayLarge),
        displayMedium = sized(ThemeTypography.displayMedium),
        displaySmall = sized(ThemeTypography.displaySmall),
        headlineLarge = sized(ThemeTypography.headlineLarge),
        headlineMedium = sized(ThemeTypography.headlineMedium),
        headlineSmall = sized(ThemeTypography.headlineSmall),
        titleLarge = sized(ThemeTypography.titleLarge),
        titleMedium = sized(ThemeTypography.titleMedium),
        titleSmall = sized(ThemeTypography.titleSmall),
        bodyLarge = sized(ThemeTypography.bodyLarge),
        bodyMedium = sized(ThemeTypography.bodyMedium),
        bodySmall = sized(ThemeTypography.bodySmall),
        labelLarge = sized(ThemeTypography.labelLarge),
        labelMedium = sized(ThemeTypography.labelMedium),
        labelSmall = sized(ThemeTypography.labelSmall),
    )
}

val LocalSenkoIdentity = compositionLocalOf { DayIdentity }

@Composable
fun senkoFabColor(): Color = ChatColors.fabAccent

/** Application preference lookup is separate from the theme's system default. */
@Composable
fun senkoAppDarkTheme(): Boolean {
    val mode = getAppearancePrefs(LocalContext.current).getInt(KEY_THEME_MODE, 0)
    return when (mode) {
        1 -> false
        2 -> true
        else -> isSystemInDarkTheme()
    }
}

@Composable
fun SenkoTheme(
    darkTheme: Boolean = isSystemInDarkTheme(),
    fontScale: Float = 1f,
    content: @Composable () -> Unit,
) {
    CompositionLocalProvider(
        LocalChatPalette provides if (darkTheme) DarkChatPalette else LightChatPalette,
        LocalSenkoIdentity provides if (darkTheme) NightIdentity else DayIdentity,
        LocalSenkoPalette provides if (darkTheme) SenkoPaletteNight else SenkoPaletteDay,
        LocalReduceMotion provides rememberReduceMotion(),
        LocalSenkoTextScale provides fontScale,
    ) {
        MaterialTheme(
            colorScheme = if (darkTheme) NightScheme else DayScheme,
            typography = typographyAtScale(fontScale),
            shapes = ThemeShapes,
            content = content,
        )
    }
}
