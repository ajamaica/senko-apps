package com.usesenko.app.ui.settings.appearance

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.usesenko.app.data.repository.AppIconRepository.Variant

internal interface AppearanceSettingsStore {
    fun readTheme(): Int
    fun readColorTheme(): Int
    fun readLanguage(): String
    fun readIcon(): Variant
    fun readFonts(): List<Int>
    fun readShowMascot(): Boolean
    fun writeTheme(value: Int)
    fun writeColorTheme(value: Int)
    fun writeLanguage(value: String)
    fun applyLanguage(value: String)
    fun applyIcon(value: Variant): Boolean
    fun showIconError()
    fun writeFont(index: Int, value: Int)
    fun resetFonts()
    fun writeShowMascot(value: Boolean)
}

internal class AppearanceSettingsModel(private val store: AppearanceSettingsStore) {
    var themeMode by mutableIntStateOf(store.readTheme())
        private set
    var colorTheme by mutableIntStateOf(store.readColorTheme())
        private set
    var icon by mutableStateOf(store.readIcon())
        private set
    var language by mutableStateOf(store.readLanguage())
        private set
    var fontLevels by mutableStateOf(store.readFonts())
        private set
    var showMascot by mutableStateOf(store.readShowMascot())
        private set
    var showLanguagePicker by mutableStateOf(false)
        private set
    val fontsModified: Boolean get() = fontLevels.any { it != 0 }

    fun selectTheme(value: Int, onThemeChanged: (Int) -> Unit = {}) {
        themeMode = value
        store.writeTheme(value)
        onThemeChanged(value)
    }
    fun selectColorTheme(value: Int) {
        colorTheme = value
        store.writeColorTheme(value)
    }
    fun selectIcon(value: Variant) {
        if (value == icon) return
        if (store.applyIcon(value)) icon = store.readIcon() else store.showIconError()
    }
    fun selectShowMascot(value: Boolean) {
        showMascot = value
        store.writeShowMascot(value)
    }
    fun openLanguagePicker() { showLanguagePicker = true }
    fun dismissLanguagePicker() { showLanguagePicker = false }
    fun selectLanguage(value: String) {
        showLanguagePicker = false
        language = value
        store.writeLanguage(value)
        store.applyLanguage(value)
    }
    fun commitFont(index: Int, value: Int) {
        fontLevels = fontLevels.toMutableList().also { it[index] = value }
        store.writeFont(index, value)
    }
    fun resetFonts() {
        fontLevels = listOf(0, 0, 0)
        store.resetFonts()
    }
}
