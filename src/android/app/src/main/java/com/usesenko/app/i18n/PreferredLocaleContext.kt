package com.usesenko.app.i18n

import android.content.Context
import android.content.res.Configuration
import android.content.res.Resources
import android.os.Build
import android.os.LocaleList
import com.usesenko.app.ui.settings.KEY_LANGUAGE
import com.usesenko.app.ui.settings.PREF_APPEARANCE
import java.util.Locale

/** Applies the stored language on Android versions without platform app locales. */
object LocaleWrap {
    fun localized(context: Context): Context = wrap(context)

    fun wrap(base: Context): Context {
        if (Build.VERSION.SDK_INT >= 33) return base
        val saved = base.getSharedPreferences(PREF_APPEARANCE, Context.MODE_PRIVATE)
            .getString(KEY_LANGUAGE, "")
        val deviceLocales = Resources.getSystem().configuration.locales
        val inherited = (0 until deviceLocales.size()).map { deviceLocales[it] }
        val selected = effectiveLocales(Build.VERSION.SDK_INT, saved, inherited) ?: return base
        Locale.setDefault(selected.first())
        val override = Configuration()
        override.setLocales(LocaleList(*selected.toTypedArray()))
        return base.createConfigurationContext(override)
    }

    internal fun resolveLocale(sdkInt: Int, savedCode: String?): Locale? =
        if (sdkInt >= 33 || savedCode.isNullOrBlank()) null
        else Locale.forLanguageTag(savedCode.replace('_', '-'))

    internal fun effectiveLocales(sdkInt: Int, savedCode: String?, system: List<Locale>): List<Locale>? {
        if (sdkInt >= 33) return null
        val preferred = resolveLocale(sdkInt, savedCode)
        return when {
            preferred != null -> listOf(preferred)
            system.isNotEmpty() -> system
            else -> listOf(Locale.getDefault())
        }
    }

    internal fun effectiveLocale(sdkInt: Int, savedCode: String?, system: Locale): Locale? =
        if (sdkInt >= 33) null else resolveLocale(sdkInt, savedCode) ?: system
}
