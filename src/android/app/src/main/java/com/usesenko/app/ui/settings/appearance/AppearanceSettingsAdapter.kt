package com.usesenko.app.ui.settings.appearance

import android.app.Activity
import android.app.LocaleManager
import android.content.Context
import android.os.Build
import android.os.LocaleList
import com.usesenko.app.R
import com.usesenko.app.data.repository.AppIconRepository
import com.usesenko.app.managed.SenkoMascot
import com.usesenko.app.notification.NotificationChannels
import com.usesenko.app.ui.settings.KEY_COLOR_THEME
import com.usesenko.app.ui.settings.KEY_FONT_APP_BASE
import com.usesenko.app.ui.settings.KEY_FONT_CHAT_INPUT
import com.usesenko.app.ui.settings.KEY_FONT_MESSAGE
import com.usesenko.app.ui.settings.KEY_LANGUAGE
import com.usesenko.app.ui.settings.KEY_THEME_MODE
import com.usesenko.app.ui.settings.getAppearancePrefs
import com.usesenko.app.ui.theme.SenkoAppTheme
import com.usesenko.app.ui.theme.SenkoAppThemeState

/** [showNote] shows a passing note on the Appearance page (the icon could not be changed). */
internal class AppearanceSettingsAdapter(
    private val context: Context,
    private val showNote: (String) -> Unit,
) : AppearanceSettingsStore {
    private val prefs = getAppearancePrefs(context)
    private val fontKeys = listOf(KEY_FONT_CHAT_INPUT, KEY_FONT_MESSAGE, KEY_FONT_APP_BASE)
    override fun readTheme() = prefs.getInt(KEY_THEME_MODE, 0)
    override fun readColorTheme() = prefs.getInt(KEY_COLOR_THEME, 0)
    override fun readLanguage() = prefs.getString(KEY_LANGUAGE, "") ?: ""
    override fun readIcon() = AppIconRepository.current(context)
    override fun readFonts() = fontKeys.map { prefs.getInt(it, 0) }
    override fun readShowMascot() = SenkoMascot.get(context).enabled
    override fun writeShowMascot(value: Boolean) = SenkoMascot.get(context).updateEnabled(value)
    override fun writeTheme(value: Int) { prefs.edit().putInt(KEY_THEME_MODE, value).apply() }
    override fun writeColorTheme(value: Int) {
        prefs.edit().putInt(KEY_COLOR_THEME, value).apply()
        SenkoAppThemeState.set(context, SenkoAppTheme.fromId(value))
    }
    override fun writeLanguage(value: String) { prefs.edit().putString(KEY_LANGUAGE, value).apply() }
    override fun applyIcon(value: AppIconRepository.Variant) = AppIconRepository.apply(context, value)
    override fun showIconError() {
        showNote(context.getString(R.string.appearance_icon_error))
    }
    override fun writeFont(index: Int, value: Int) { prefs.edit().putInt(fontKeys[index], value).apply() }
    override fun resetFonts() { prefs.edit().apply { fontKeys.forEach { putInt(it, 0) } }.apply() }
    override fun applyLanguage(value: String) {
        applyAppearanceLanguage(
            sdkInt = Build.VERSION.SDK_INT, code = value,
            setLocales = { code ->
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    context.getSystemService(LocaleManager::class.java)?.applicationLocales =
                        if (code.isEmpty()) LocaleList.getEmptyLocaleList() else LocaleList.forLanguageTags(code)
                }
            },
            refreshChannels = { NotificationChannels.refreshAll(context.applicationContext) },
            recreate = { (context as? Activity)?.recreate() },
        )
    }
}

internal fun applyAppearanceLanguage(
    sdkInt: Int,
    code: String,
    setLocales: (String) -> Unit,
    refreshChannels: () -> Unit,
    recreate: () -> Unit,
) {
    if (sdkInt >= 33) setLocales(code) else {
        refreshChannels()
        recreate()
    }
}
