package com.usesenko.app.ui.settings

import android.content.Context
import android.content.SharedPreferences
import android.graphics.Bitmap
import androidx.annotation.StringRes
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.KeyboardReturn
import androidx.compose.material.icons.automirrored.outlined.Send
import androidx.compose.material.icons.outlined.Bolt
import androidx.compose.material.icons.outlined.BrightnessAuto
import androidx.compose.material.icons.outlined.ChatBubbleOutline
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.DarkMode
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.History
import androidx.compose.material.icons.outlined.Home
import androidx.compose.material.icons.outlined.Keyboard
import androidx.compose.material.icons.outlined.Language
import androidx.compose.material.icons.outlined.LightMode
import androidx.compose.material.icons.outlined.Pets
import androidx.compose.material.icons.outlined.Psychology
import androidx.compose.material.icons.outlined.RestartAlt
import androidx.compose.material.icons.outlined.ScreenLockPortrait
import androidx.compose.material.icons.outlined.Visibility
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.painter.BitmapPainter
import androidx.compose.ui.graphics.painter.Painter
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.core.content.res.ResourcesCompat
import androidx.core.graphics.drawable.toBitmap
import com.usesenko.app.R
import com.usesenko.app.data.repository.AppIconRepository
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoSliderRow
import com.usesenko.app.ui.components.rememberSenkoPassingNoteState
import com.usesenko.app.ui.settings.appearance.AppearanceSettingsAdapter
import com.usesenko.app.ui.settings.appearance.AppearanceSettingsModel
import com.usesenko.app.ui.settings.kit.ChoiceRow
import com.usesenko.app.ui.settings.kit.NavigationRow
import com.usesenko.app.ui.settings.kit.SettingsBlock
import com.usesenko.app.ui.settings.kit.SettingsGroup
import com.usesenko.app.ui.settings.kit.SettingsPage
import com.usesenko.app.ui.settings.kit.SwitchRow
import com.usesenko.app.ui.theme.ChatColors
import com.usesenko.app.ui.theme.SenkoAppTheme
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.themeColors
import kotlin.math.roundToInt

const val PREF_APPEARANCE = "appearance_prefs"

/** Int: 0 system, 1 light, 2 dark. */
const val KEY_THEME_MODE = "theme_mode"

/** Int: 0 Senko, 1 Blossom, 2 Terminal (`SenkoAppTheme.id`). */
const val KEY_COLOR_THEME = "color_theme"
const val KEY_SHOW_MASCOT = "show_home_mascot"

/** Int: 0 auto, 1 last session, 2 new chat, 3 home (default). */
const val KEY_LAUNCH_SESSION = "launch_session"

/** Int: 0 inserts a newline (default), 1 sends. */
const val KEY_RETURN_KEY_BEHAVIOR = "returnKeyBehavior"
const val KEY_KEEP_SCREEN_AWAKE = "keepScreenAwakeDuringTasks"
const val KEY_TOOL_PREVIEW = "tool_preview"
const val KEY_AUTO_FOCUS_AFTER_REPLY = "chat.autoFocusAfterReply"
const val KEY_SHOW_CHAT_TITLE = "appearance.show_chat_title"
const val KEY_AUTO_EXPAND_THINKING = "chat.autoExpandThinking"
const val KEY_AUTO_GROUPING = "autoGroupingEnabled"

// Font levels are stored as Int in fontScaleValues; 0 is the default size.
const val KEY_FONT_CHAT_INPUT = "font_chat_input"
const val KEY_FONT_MESSAGE = "font_message"
const val KEY_FONT_APP_BASE = "font_app_base"

/** String: a language tag from [languageOptions]; empty follows the system. */
const val KEY_LANGUAGE = "app_language"

fun returnKeySendsMessage(context: Context): Boolean =
    getAppearancePrefs(context).getInt(KEY_RETURN_KEY_BEHAVIOR, 0) == 1

fun keepScreenAwakeEnabled(context: Context): Boolean =
    getAppearancePrefs(context).getBoolean(KEY_KEEP_SCREEN_AWAKE, false)

fun autoGroupingEnabled(context: Context): Boolean =
    getAppearancePrefs(context).getBoolean(KEY_AUTO_GROUPING, true)

fun autoExpandThinkingEnabled(context: Context): Boolean =
    getAppearancePrefs(context).getBoolean(KEY_AUTO_EXPAND_THINKING, true)

// Keep launcher previews compact on tablets and foldables.
private val APP_ICON_TILE_MAX_WIDTH = 96.dp

/** Font scale levels matching iOS: XS(-2) Small(-1) Default(0) Medium(1) Large(2) XL(3) */
private val fontScaleLabels = listOf(
    R.string.appearance_font_scale_xs,
    R.string.appearance_font_scale_small,
    R.string.common_default,
    R.string.appearance_font_scale_medium,
    R.string.appearance_font_scale_large,
    R.string.appearance_font_scale_xl,
)

private val fontScaleValues = listOf(-2, -1, 0, 1, 2, 3)

/** Text multipliers, index for index with [fontScaleValues]. */
private val fontScaleMultipliers = listOf(0.88f, 0.94f, 1.0f, 1.06f, 1.12f, 1.21f)

private data class LanguageOption(val code: String, val label: String)

/**
 * Picker order. Each non-empty code is a BCP-47 tag that must also appear in
 * res/xml/locales_config.xml. Labels are self-names and stay untranslated.
 */
private val languageOptions = listOf(
    LanguageOption("", ""),
    LanguageOption("en", "English"),
    LanguageOption("zh", "简体中文"),
    LanguageOption("zh-Hant", "繁體中文"),
    LanguageOption("ja", "日本語"),
    LanguageOption("ko", "한국어"),
    LanguageOption("fr", "Français"),
    LanguageOption("de", "Deutsch"),
    LanguageOption("ru", "Русский"),
    LanguageOption("es", "Español"),
    LanguageOption("id", "Bahasa Indonesia"),
    LanguageOption("ms", "Bahasa Melayu"),
    LanguageOption("fil", "Filipino"),
    LanguageOption("th", "ไทย"),
    LanguageOption("tr", "Türkçe"),
    LanguageOption("pl", "Polski"),
    LanguageOption("ro", "Română"),
    LanguageOption("pt-BR", "Português (Brasil)"),
    LanguageOption("hi", "हिन्दी"),
    LanguageOption("uk", "Українська"),
    LanguageOption("it", "Italiano"),
    LanguageOption("vi", "Tiếng Việt"),
    LanguageOption("nl", "Nederlands"),
    LanguageOption("ar", "العربية"),
)

fun getAppearancePrefs(context: Context): SharedPreferences =
    context.getSharedPreferences(PREF_APPEARANCE, Context.MODE_PRIVATE)

fun getThemeMode(context: Context): Int = getAppearancePrefs(context).getInt(KEY_THEME_MODE, 0)

/** Multiplier for a stored level; an unknown level takes the smallest size. */
fun fontScaleForLevel(level: Int): Float =
    fontScaleMultipliers.getOrElse(fontScaleValues.indexOf(level)) { fontScaleMultipliers.first() }

/** Writes go straight to the appearance store; the screens hold mirror state. */
private fun SharedPreferences.putInt(key: String, value: Int) = edit().putInt(key, value).apply()
private fun SharedPreferences.putBoolean(key: String, value: Boolean) = edit().putBoolean(key, value).apply()

@Composable
fun AppearanceScreen(
    onBack: () -> Unit,
    onThemeChanged: (Int) -> Unit = {},
) {
    val context = LocalContext.current
    val notes = rememberSenkoPassingNoteState()
    val model = remember { AppearanceSettingsModel(AppearanceSettingsAdapter(context) { notes.show(it, Icons.Outlined.ErrorOutline) }) }
    val systemLabel = stringResource(R.string.appearance_theme_system)

    SettingsPage(title = stringResource(R.string.appearance_title), onBack = onBack, notes = notes) {
        SettingsGroup(
            header = stringResource(R.string.appearance_section_theme),
            framed = false,
            footer = stringResource(R.string.appearance_theme_footer),
        ) {
            ThemePicker(selected = model.themeMode) { mode ->
                model.selectTheme(mode, onThemeChanged)
            }
            ColorThemePicker(selected = model.colorTheme, onSelect = model::selectColorTheme)
        }

        // Alias identifiers are kept so existing launcher selections survive updates.
        SettingsGroup(
            header = stringResource(R.string.appearance_section_app_icon),
            footer = stringResource(R.string.appearance_app_icon_footer),
        ) {
            AppIconPicker(selected = model.icon, onSelect = model::selectIcon)
        }

        SettingsGroup(
            header = stringResource(R.string.home_title),
            footer = stringResource(R.string.appearance_show_mascot_footer),
        ) {
            SwitchRow(
                title = stringResource(R.string.appearance_show_mascot),
                checked = model.showMascot,
                onCheckedChange = model::selectShowMascot,
                icon = Icons.Outlined.Pets,
            )
        }

        SettingsGroup(
            header = stringResource(R.string.appearance_section_font_size),
            footer = stringResource(R.string.appearance_font_size_footer),
        ) {
            FontSizeControls(model)
        }

        SettingsGroup {
            NavigationRow(
                userContent = true,
                icon = Icons.Outlined.Language,
                title = stringResource(R.string.appearance_section_language),
                subtitle = languageOptions.firstOrNull { it.code == model.language }?.label
                    ?.takeIf { it.isNotEmpty() } ?: systemLabel,
                onClick = model::openLanguagePicker,
            )
        }
    }

    if (model.showLanguagePicker) {
        LanguagePicker(
            selected = model.language,
            systemLabel = systemLabel,
            onDismiss = model::dismissLanguagePicker,
            onSelect = model::selectLanguage,
        )
    }
}

private data class ThemeOption(@StringRes val label: Int, val icon: ImageVector)

private val themeOptions = listOf(
    ThemeOption(R.string.appearance_theme_system, Icons.Outlined.BrightnessAuto),
    ThemeOption(R.string.appearance_theme_light, Icons.Outlined.LightMode),
    ThemeOption(R.string.appearance_theme_dark, Icons.Outlined.DarkMode),
)

/** System / Light / Dark as three tiles; the index is the stored theme mode. */
@Composable
private fun ThemePicker(selected: Int, onSelect: (Int) -> Unit) {
    com.usesenko.app.ui.components.SenkoModeControl(
        modes = themeOptions.mapIndexed { index, option ->
            com.usesenko.app.ui.components.SuiteMode(index, stringResource(option.label), option.icon)
        }, selection = selected, onSelect = onSelect,
        modifier = Modifier.selectableGroup(),
    )
}

/**
 * Senko / Blossom / Terminal. Each tile is drawn in its own theme's colours, in the appearance on screen, so the
 * choice can be seen before it is made.
 */
@Composable
private fun ColorThemePicker(selected: Int, onSelect: (Int) -> Unit) {
    val dark = ChatColors.isDark
    val picked = SenkoAppTheme.fromId(selected)
    Row(
        modifier = Modifier.fillMaxWidth().padding(top = SenkoSpace.s12).selectableGroup(),
        horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s12, Alignment.CenterHorizontally),
    ) {
        for (theme in SenkoAppTheme.entries) {
            val isSelected = theme == picked
            val colors = themeColors(theme, dark).scheme
            val shape = RoundedCornerShape(SenkoRadius.lg)
            Column(
                modifier = Modifier
                    .weight(1f)
                    .clip(shape)
                    .selectable(selected = isSelected, role = Role.RadioButton, onClick = { if (!isSelected) onSelect(theme.id) }),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(SenkoSpace.s6),
            ) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(shape)
                        .background(colors.background)
                        .border(
                            width = if (isSelected) SenkoBorder.strong else SenkoBorder.hairline,
                            color = if (isSelected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outlineVariant,
                            shape = shape,
                        )
                        .padding(SenkoSpace.s12),
                ) {
                    val card = RoundedCornerShape(SenkoRadius.sm)
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(card)
                            .background(colors.surfaceContainer)
                            .border(SenkoBorder.regular, colors.outlineVariant, card)
                            .padding(SenkoSpace.s8),
                        horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s6),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Box(Modifier.size(SenkoSpace.s14).clip(CircleShape).background(colors.primary))
                        Box(Modifier.weight(1f).height(SenkoSpace.s6).clip(CircleShape).background(colors.onSurface))
                    }
                }
                Text(
                    stringResource(theme.labelRes),
                    style = MaterialTheme.typography.bodySmall,
                    fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Normal,
                    color = if (isSelected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface,
                )
            }
        }
    }
}

private val SenkoAppTheme.labelRes: Int
    @StringRes get() = when (this) {
        SenkoAppTheme.Senko -> R.string.appearance_color_theme_senko
        SenkoAppTheme.Blossom -> R.string.appearance_color_theme_blossom
        SenkoAppTheme.Terminal -> R.string.appearance_color_theme_terminal
    }

private data class IconOption(val variant: AppIconRepository.Variant, @StringRes val label: Int, val mipmap: Int)

private val iconOptions = listOf(
    // The app's own icon is the cat. The copper mark stays as a choice.
    IconOption(AppIconRepository.Variant.Auto, R.string.appearance_app_icon_senko, R.mipmap.ic_launcher),
    IconOption(AppIconRepository.Variant.ClassicLight, R.string.appearance_app_icon_light, R.mipmap.ic_launcher_classic_light),
    IconOption(AppIconRepository.Variant.ClassicDark, R.string.appearance_app_icon_dark, R.mipmap.ic_launcher_classic_dark),
)

/** Launcher icon variants as previews of the real launcher art. */
@Composable
private fun AppIconPicker(selected: AppIconRepository.Variant, onSelect: (AppIconRepository.Variant) -> Unit) {
    Row(
        modifier = Modifier.fillMaxWidth().padding(16.dp).selectableGroup(),
        horizontalArrangement = Arrangement.spacedBy(12.dp, Alignment.CenterHorizontally),
    ) {
        for (option in iconOptions) {
            // The cat was a separate choice before it became the app's own icon.
            // Someone on that launcher entry already has this look, and stays on it:
            // switching entries can drop the icon from the home screen.
            val isSelected = selected == option.variant ||
                (option.variant == AppIconRepository.Variant.Auto && selected == AppIconRepository.Variant.Senko)
            val shape = RoundedCornerShape(SenkoRadius.lg)
            Column(
                modifier = Modifier
                    .weight(1f, fill = false)
                    .widthIn(max = APP_ICON_TILE_MAX_WIDTH)
                    .clip(shape)
                    .selectable(selected = isSelected, role = Role.RadioButton, onClick = { if (!isSelected) onSelect(option.variant) }),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Image(
                    painter = launcherPreview(option.mipmap),
                    contentDescription = null,
                    modifier = Modifier
                        .fillMaxWidth()
                        .aspectRatio(1f)
                        .clip(shape)
                        .border(
                            width = if (isSelected) SenkoBorder.strong else SenkoBorder.hairline,
                            color = if (isSelected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outlineVariant,
                            shape = shape,
                        ),
                )
                Text(
                    stringResource(option.label),
                    style = MaterialTheme.typography.bodySmall,
                    fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Normal,
                    color = if (isSelected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface,
                )
            }
        }
    }
}

/**
 * painterResource() can't decode adaptive-icon XML (mipmap-anydpi-v26), so the
 * drawable is rasterised. Keyed on uiMode so themed art follows dark mode.
 */
@Composable
private fun launcherPreview(mipmap: Int): Painter {
    val context = LocalContext.current
    val uiMode = LocalConfiguration.current.uiMode
    return remember(mipmap, uiMode) {
        val bitmap = ResourcesCompat.getDrawable(context.resources, mipmap, context.theme)
            ?.toBitmap(width = 384, height = 384)
            ?: Bitmap.createBitmap(1, 1, Bitmap.Config.ARGB_8888)
        BitmapPainter(bitmap.asImageBitmap())
    }
}

/** Chat input, message and app text sizes, with a reset once any differs from default. */
@Composable
private fun FontSizeControls(model: AppearanceSettingsModel) {
    val labels = listOf(R.string.appearance_font_chat_input, R.string.appearance_font_message, R.string.appearance_font_app_base)
    labels.forEachIndexed { i, label ->
        FontScaleRow(label = stringResource(label), level = model.fontLevels[i]) { level ->
            model.commitFont(i, level)
        }
    }
    if (model.fontsModified) {
        Row(Modifier.fillMaxWidth().padding(vertical = 4.dp), horizontalArrangement = Arrangement.Center) {
            SenkoActionButton(stringResource(R.string.appearance_font_reset), Icons.Outlined.RestartAlt, model::resetFonts,
                kind = SenkoActionKind.Secondary)
        }
    }
}

/** One text size as a Style slider row: the level's name trails, and the size is written when the thumb is let go. */
@Composable
private fun FontScaleRow(label: String, level: Int, onLevelChange: (Int) -> Unit) {
    val index = fontScaleValues.indexOf(level).coerceIn(0, fontScaleValues.lastIndex)
    var position by remember(level) { mutableFloatStateOf(index.toFloat()) }
    val valueLabel = stringResource(fontScaleLabels.getOrElse(position.roundToInt()) { R.string.common_default })
    SettingsBlock(spacing = 0.dp) {
        SenkoSliderRow(
            label = label,
            value = position,
            onValueChange = { position = it },
            valueRange = 0f..fontScaleValues.lastIndex.toFloat(),
            valueText = valueLabel,
            steps = fontScaleValues.size - 2,
            onValueChangeFinished = {
                val snapped = position.roundToInt().coerceIn(0, fontScaleValues.lastIndex)
                position = snapped.toFloat()
                onLevelChange(fontScaleValues[snapped])
            },
        )
    }
}

@Composable
private fun LanguagePicker(
    selected: String,
    systemLabel: String,
    onDismiss: () -> Unit,
    onSelect: (String) -> Unit,
) {
    SenkoDialog(
        title = stringResource(R.string.appearance_section_language),
        text = null,
        actions = listOf(SenkoDialogAction(stringResource(android.R.string.cancel), Icons.Outlined.Close, onClick = onDismiss)),
        onDismiss = onDismiss,
    ) {
        Column(Modifier.verticalScroll(rememberScrollState()).selectableGroup()) {
            for (lang in languageOptions) {
                ChoiceRow(
                    userContent = true,
                    title = if (lang.code.isEmpty()) systemLabel else lang.label,
                    selected = selected == lang.code,
                    onSelect = { onSelect(lang.code) },
                )
            }
        }
    }
}

@Composable
fun ChatPreferencesScreen(onBack: () -> Unit) {
    val context = LocalContext.current
    val prefs = remember { getAppearancePrefs(context) }
    var launchSession by remember { mutableIntStateOf(prefs.getInt(KEY_LAUNCH_SESSION, 3)) }
    var returnKey by remember { mutableIntStateOf(prefs.getInt(KEY_RETURN_KEY_BEHAVIOR, 0)) }

    SettingsPage(title = stringResource(R.string.appearance_chat_preferences), onBack = onBack) {
        // Index is the stored value: 0 Auto, 1 Last session, 2 New chat, 3 Home.
        SettingsGroup(
            modifier = Modifier.selectableGroup(),
            header = stringResource(R.string.chatprefs_when_opens),
            footer = stringResource(R.string.appearance_launch_footer),
        ) {
            listOf(
                R.string.appearance_launch_auto to Icons.Outlined.Bolt,
                R.string.appearance_launch_last to Icons.Outlined.History,
                R.string.appearance_launch_new to Icons.Outlined.ChatBubbleOutline,
                R.string.appearance_launch_home to Icons.Outlined.Home,
            ).forEachIndexed { value, (label, icon) ->
                ChoiceRow(
                    icon = icon,
                    title = stringResource(label),
                    selected = launchSession == value,
                    onSelect = {
                        launchSession = value
                        prefs.putInt(KEY_LAUNCH_SESSION, value)
                    },
                )
            }
        }

        // 0 Newline (default), 1 Send, as on iOS. Hardware Shift+Enter always
        // inserts a newline; ChatScreen's key handler reads this.
        SettingsGroup(
            modifier = Modifier.selectableGroup(),
            header = stringResource(R.string.chatprefs_typing),
            footer = stringResource(R.string.appearance_return_key_footer),
        ) {
            listOf(
                R.string.appearance_return_key_newline to Icons.AutoMirrored.Outlined.KeyboardReturn,
                R.string.appearance_return_key_send to Icons.AutoMirrored.Outlined.Send,
            ).forEachIndexed { value, (label, icon) ->
                ChoiceRow(
                    icon = icon,
                    title = stringResource(label),
                    selected = returnKey == value,
                    onSelect = {
                        returnKey = value
                        prefs.putInt(KEY_RETURN_KEY_BEHAVIOR, value)
                    },
                )
            }
            // [T-keyboard-auto-pop default flip] On by default.
            PreferenceSwitchRow(prefs, KEY_AUTO_FOCUS_AFTER_REPLY, default = true,
                title = R.string.chatprefs_keyboard_after_reply, icon = Icons.Outlined.Keyboard)
        }

        SettingsGroup(
            header = stringResource(R.string.chatprefs_while_working),
            footer = stringResource(R.string.chatprefs_while_working_footer),
        ) {
            // Holds FLAG_KEEP_SCREEN_ON while a task runs (iOS: isIdleTimerDisabled).
            // Off by default: the battery cost is real.
            PreferenceSwitchRow(prefs, KEY_KEEP_SCREEN_AWAKE, default = false,
                title = R.string.chatprefs_keep_awake, icon = Icons.Outlined.ScreenLockPortrait)
            PreferenceSwitchRow(prefs, KEY_TOOL_PREVIEW, default = true,
                title = R.string.chatprefs_tool_previews, icon = Icons.Outlined.Visibility)
            // [T-thinking-auto-expand-toggle] Only the streaming auto-expand;
            // tapping a thinking block always works.
            PreferenceSwitchRow(prefs, KEY_AUTO_EXPAND_THINKING, default = true,
                title = R.string.chatprefs_thinking_live, icon = Icons.Outlined.Psychology)
        }

        SettingsGroup(
            header = stringResource(R.string.chatprefs_chats),
            footer = stringResource(R.string.appearance_auto_grouping_footer),
        ) {
            // T-chat-title-pill: also settable via `senko-config set appearance.show_chat_title`.
            PreferenceSwitchRow(prefs, KEY_SHOW_CHAT_TITLE, default = true,
                title = R.string.appearance_show_chat_title, subtitle = R.string.appearance_show_chat_title_subtitle,
                icon = Icons.Outlined.ChatBubbleOutline)
            // T-android-auto-grouping: rides the title-generation call, no extra request.
            PreferenceSwitchRow(prefs, KEY_AUTO_GROUPING, default = true,
                title = R.string.chatprefs_group_new_chats, icon = Icons.Outlined.Folder)
        }
    }
}

/** A switch row bound to a boolean in the appearance store. */
@Composable
private fun PreferenceSwitchRow(
    prefs: SharedPreferences,
    key: String,
    default: Boolean,
    @StringRes title: Int,
    icon: ImageVector,
    @StringRes subtitle: Int? = null,
) {
    var checked by remember(key) { mutableStateOf(prefs.getBoolean(key, default)) }
    SwitchRow(
        icon = icon,
        title = stringResource(title),
        subtitle = subtitle?.let { stringResource(it) },
        checked = checked,
        onCheckedChange = {
            checked = it
            prefs.putBoolean(key, it)
        },
    )
}

