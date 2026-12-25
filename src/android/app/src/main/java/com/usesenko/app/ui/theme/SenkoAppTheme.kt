package com.usesenko.app.ui.theme

import android.content.Context
import androidx.compose.material3.ColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalContext
import com.usesenko.app.ui.settings.KEY_COLOR_THEME
import com.usesenko.app.ui.settings.getAppearancePrefs

/**
 * The colour theme picked in Settings › Appearance. A theme changes colours only; light and dark stay a separate
 * choice. `id` is the stored value and `key` the theme's name in `src/style/themes.json`. The names are proper
 * names and are not translated.
 */
enum class SenkoAppTheme(val id: Int, val label: String) {
    Senko(0, "Senko"),
    Blossom(1, "Blossom"),
    Terminal(2, "Terminal");

    val key: String get() = name.lowercase()

    companion object {
        fun fromId(id: Int): SenkoAppTheme = entries.firstOrNull { it.id == id } ?: Senko
    }
}

/** Everything `SenkoTheme` hands out for one theme in one appearance. */
internal class ThemeColors(
    val scheme: ColorScheme,
    val chat: ChatPalette,
    val palette: SenkoPalette,
    val identity: SenkoIdentityPalette,
)

private fun scheme(base: ColorScheme, t: ThemeTones): ColorScheme = base.copy(
    background = t.paper, surface = t.paper, surfaceContainerLowest = t.paper,
    surfaceContainer = t.surface, surfaceContainerLow = t.surface, surfaceVariant = t.surface,
    surfaceContainerHigh = t.raised, surfaceContainerHighest = t.raised,
    onBackground = t.ink, onSurface = t.ink, onSurfaceVariant = t.secondary,
    outline = t.line, outlineVariant = t.line,
    primary = t.ember, surfaceTint = t.ember, onPrimary = t.onEmber,
    primaryContainer = t.primaryContainer, onPrimaryContainer = t.onPrimaryContainer,
    secondary = t.secondaryRole, onSecondary = t.onSecondary,
    secondaryContainer = t.secondaryContainer, onSecondaryContainer = t.onSecondaryContainer,
    tertiary = t.tertiary, onTertiary = t.onTertiary,
    tertiaryContainer = t.tertiaryContainer, onTertiaryContainer = t.onTertiaryContainer,
)

/** Code blocks are dark in both appearances, so they take the theme's night paper and ink. */
private fun chat(base: ChatPalette, t: ThemeTones, night: ThemeTones): ChatPalette = base.copy(
    background = t.paper,
    secondaryBg = t.surface, inputBg = t.surface, inputIconBg = t.surface, toolBg = t.surface,
    toolCapsuleBg = t.surface, sheetHeaderBg = t.surface,
    inputIconBorder = t.line, inputBorder = t.line, toolBorder = t.line, separator = t.line,
    tableBorder = t.line, thumbnailBorder = t.line, sheetHeaderBorder = t.line,
    primaryText = t.ink,
    secondaryText = t.secondary, tertiaryText = t.secondary, warningText = t.secondary,
    userBubble = t.raised, inlineCodeBg = t.raised,
    sendButton = t.ember, link = t.ember, thinking = t.ember, inlineCodeText = t.ember,
    sendButtonDisabled = t.ember.copy(alpha = 0x59 / 255f),
    codeBlockBg = night.paper, codeBlockText = night.ink,
    fabAccent = t.line,
)

private val themeColorsCache = HashMap<Pair<SenkoAppTheme, Boolean>, ThemeColors>()

/** The colours of [theme] in one appearance. The Senko theme returns the Style 1.0 objects themselves. */
internal fun themeColors(theme: SenkoAppTheme, dark: Boolean): ThemeColors = synchronized(themeColorsCache) {
    themeColorsCache.getOrPut(theme to dark) {
        val baseScheme = if (dark) NightScheme else DayScheme
        val baseChat = if (dark) DarkChatPalette else LightChatPalette
        val basePalette = if (dark) SenkoPaletteNight else SenkoPaletteDay
        val t = themeTones(theme, dark)
        val palette = if (t == null) basePalette else {
            basePalette.copy(sage = t.sage, lilac = t.lilac, peach = t.peach, sand = t.sand, promo = t.promo)
        }
        ThemeColors(
            scheme = if (t == null) baseScheme else scheme(baseScheme, t),
            chat = if (t == null) baseChat else chat(baseChat, t, checkNotNull(themeTones(theme, dark = true))),
            palette = palette,
            identity = SenkoIdentityPalette(palette.sage, palette.lilac, palette.peach, palette.sand),
        )
    }
}

/** Light and dark RGB of every role each theme replaces, by the theme's key in `themes.json`. For the unit test. */
internal val ThemeColorHex: Map<String, Map<String, Pair<Long, Long>>> by lazy {
    fun rgb(color: Color): Long = color.toArgb().toLong() and 0xFFFFFF
    SenkoAppTheme.entries.filter { it != SenkoAppTheme.Senko }.associate { theme ->
        val day = checkNotNull(themeTones(theme, dark = false))
        val night = checkNotNull(themeTones(theme, dark = true))
        fun pair(role: (ThemeTones) -> Color) = rgb(role(day)) to rgb(role(night))
        theme.key to mapOf(
            "paper" to pair { it.paper }, "surface" to pair { it.surface }, "raised" to pair { it.raised },
            "ink" to pair { it.ink }, "secondary" to pair { it.secondary }, "ember" to pair { it.ember },
            "onEmber" to pair { it.onEmber }, "line" to pair { it.line }, "sage" to pair { it.sage },
            "lilac" to pair { it.lilac }, "peach" to pair { it.peach }, "sand" to pair { it.sand },
            "promo" to pair { it.promo },
        )
    }
}

/**
 * The picked theme for the whole process. It is Compose state, so every activity's `SenkoTheme` recolours when
 * Settings changes it, with no recreation.
 */
object SenkoAppThemeState {
    @Volatile private var holder: MutableState<SenkoAppTheme>? = null

    private fun state(context: Context): MutableState<SenkoAppTheme> = holder ?: synchronized(this) {
        holder ?: mutableStateOf(
            SenkoAppTheme.fromId(getAppearancePrefs(context.applicationContext ?: context).getInt(KEY_COLOR_THEME, 0)),
        ).also { holder = it }
    }

    fun current(context: Context): SenkoAppTheme = state(context).value

    /** Settings has stored a new choice; the caller writes the preference. */
    fun set(context: Context, theme: SenkoAppTheme) {
        state(context).value = theme
    }
}

@Composable
fun senkoAppTheme(): SenkoAppTheme = SenkoAppThemeState.current(LocalContext.current)
