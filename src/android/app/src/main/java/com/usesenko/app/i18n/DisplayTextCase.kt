package com.usesenko.app.i18n

import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.platform.LocalConfiguration
import java.util.Locale

/** Uses the display configuration, including app-specific locale overrides. */
@Composable
fun String.uppercaseForDisplay(): String {
    val locales = LocalConfiguration.current.locales
    val locale = if (locales.isEmpty) Locale.getDefault() else locales[0]
    return remember(this, locale) { uppercase(locale) }
}
