package com.usesenko.app.ui.settings.appearance

import com.usesenko.app.data.repository.AppIconRepository.Variant
import com.usesenko.app.ui.settings.fontScaleForLevel
import org.junit.Assert.*
import org.junit.Test

class AppearanceSettingsModelTest {
    private class Store : AppearanceSettingsStore {
        var savedTheme = 0
        var savedColorTheme = 0
        var savedLanguage = ""
        var savedIcon = Variant.Auto
        var savedFonts = listOf(0, 0, 0)
        var iconSucceeds = true
        var savedShowMascot = true
        val events = mutableListOf<String>()
        override fun readTheme() = savedTheme
        override fun readColorTheme() = savedColorTheme
        override fun readLanguage() = savedLanguage
        override fun readIcon() = savedIcon
        override fun readFonts() = savedFonts.toList()
        override fun readShowMascot() = savedShowMascot
        override fun writeShowMascot(value: Boolean) { savedShowMascot = value; events += "mascot:$value" }
        override fun writeTheme(value: Int) { savedTheme = value; events += "theme:$value" }
        override fun writeColorTheme(value: Int) { savedColorTheme = value; events += "colorTheme:$value" }
        override fun writeLanguage(value: String) { savedLanguage = value; events += "language:$value" }
        override fun applyLanguage(value: String) { events += "apply:$value" }
        override fun applyIcon(value: Variant): Boolean {
            events += "icon:${value.id}"
            if (iconSucceeds) savedIcon = value
            return iconSucceeds
        }
        override fun showIconError() { events += "error" }
        override fun writeFont(index: Int, value: Int) {
            savedFonts = savedFonts.toMutableList().also { it[index] = value }
            events += "font:$index:$value"
        }
        override fun resetFonts() { savedFonts = listOf(0, 0, 0); events += "reset" }
    }
    @Test fun defaultsAndUnknownRawValuesArePreservedWithoutMigration() {
        val s = Store()
        val m = AppearanceSettingsModel(s)
        assertEquals(0, m.themeMode)
        assertEquals("", m.language)
        assertEquals(Variant.Auto, m.icon)
        assertEquals(listOf(0, 0, 0), m.fontLevels)
        s.savedTheme = 99; s.savedLanguage = "unknown"; s.savedFonts = listOf(99, -99, 0)
        val loaded = AppearanceSettingsModel(s)
        assertEquals(99, loaded.themeMode)
        assertEquals("unknown", loaded.language)
        assertEquals(listOf(99, -99, 0), loaded.fontLevels)
        assertEquals(0.88f, fontScaleForLevel(99), 0.0001f)
        assertEquals(0.88f, fontScaleForLevel(-99), 0.0001f)
        assertTrue(loaded.fontsModified)
        assertTrue(s.events.isEmpty())
    }
    @Test fun mascotDefaultsOnAndPersistsWhenTurnedOff() {
        val s = Store()
        val m = AppearanceSettingsModel(s)
        assertTrue(m.showMascot)
        m.selectShowMascot(false)
        assertFalse(m.showMascot)
        assertEquals(listOf("mascot:false"), s.events)
        assertFalse(AppearanceSettingsModel(s).showMascot)
    }
    @Test fun themeUpdatesStateAndPersistenceBeforeOptionalCallback() {
        val s = Store()
        val m = AppearanceSettingsModel(s)
        m.selectTheme(2) {
            assertEquals(2, m.themeMode)
            assertEquals(2, s.savedTheme)
            s.events += "callback:$it"
        }
        assertEquals(listOf("theme:2", "callback:2"), s.events)
        m.selectTheme(2)
        assertEquals(listOf("theme:2", "callback:2", "theme:2"), s.events)
        assertEquals(2, AppearanceSettingsModel(s).themeMode)
    }
    @Test fun colorThemeDefaultsToSenkoAndPersistsForReentry() {
        val s = Store()
        val m = AppearanceSettingsModel(s)
        assertEquals(0, m.colorTheme)
        m.selectColorTheme(2)
        assertEquals(2, m.colorTheme)
        assertEquals(listOf("colorTheme:2"), s.events)
        assertEquals(2, AppearanceSettingsModel(s).colorTheme)
        assertEquals(0, m.themeMode)
    }
    @Test fun externalWritesKeepMountedStateStaleButReentryReadsCurrentValues() {
        val s = Store()
        val m = AppearanceSettingsModel(s)
        s.savedTheme = 1; s.savedLanguage = "ja"; s.savedFonts = listOf(-1, 2, 1)
        assertEquals(0, m.themeMode)
        assertEquals("", m.language)
        assertEquals(listOf(0, 0, 0), m.fontLevels)
        val reopened = AppearanceSettingsModel(s)
        assertEquals(1, reopened.themeMode)
        assertEquals("ja", reopened.language)
        assertEquals(listOf(-1, 2, 1), reopened.fontLevels)
    }
    @Test fun iconNoOpSuccessAndFailureKeepExistingSelectionPolicy() {
        val s = Store()
        val m = AppearanceSettingsModel(s)
        m.selectIcon(Variant.Auto)
        assertTrue(s.events.isEmpty())
        m.selectIcon(Variant.ClassicDark)
        assertEquals(Variant.ClassicDark, m.icon)
        assertEquals(Variant.ClassicDark, AppearanceSettingsModel(s).icon)
        s.iconSucceeds = false
        m.selectIcon(Variant.Senko)
        assertEquals(Variant.ClassicDark, m.icon)
        assertEquals(listOf("icon:classic_dark", "icon:senko", "error"), s.events)
    }
    @Test fun cancelAndSelectionOrderKeepLanguagePolicyIncludingSameValue() {
        val s = Store()
        val m = AppearanceSettingsModel(s)
        m.openLanguagePicker()
        assertTrue(m.showLanguagePicker)
        m.dismissLanguagePicker()
        assertFalse(m.showLanguagePicker)
        assertTrue(s.events.isEmpty())
        m.openLanguagePicker()
        m.selectLanguage("ja")
        assertFalse(m.showLanguagePicker)
        assertEquals("ja", m.language)
        m.selectLanguage("ja")
        m.selectLanguage("")
        assertEquals(listOf("language:ja", "apply:ja", "language:ja", "apply:ja", "language:", "apply:"), s.events)
        assertEquals("", AppearanceSettingsModel(s).language)
    }
    @Test fun independentFontCommitsAndSingleResetPersistForReentry() {
        val s = Store()
        val m = AppearanceSettingsModel(s)
        m.commitFont(0, -1); m.commitFont(1, 2); m.commitFont(2, 1)
        assertEquals(listOf(-1, 2, 1), m.fontLevels)
        assertEquals(listOf(-1, 2, 1), AppearanceSettingsModel(s).fontLevels)
        assertTrue(m.fontsModified)
        m.resetFonts()
        assertFalse(m.fontsModified)
        assertEquals(listOf(0, 0, 0), AppearanceSettingsModel(s).fontLevels)
        assertEquals(listOf("font:0:-1", "font:1:2", "font:2:1", "reset"), s.events)
    }
    @Test fun api33LanguageUsesOnlyLocaleManagerForSystemAndExplicitTags() {
        val events = mutableListOf<String>()
        for (code in listOf("", "zh-Hant", "pt-BR")) {
            applyAppearanceLanguage(33, code, { events += "locales:$it" },
                { events += "channels" }, { events += "recreate" })
        }
        assertEquals(listOf("locales:", "locales:zh-Hant", "locales:pt-BR"), events)
    }
    @Test fun pre33RefreshesChannelsBeforeRecreation() {
        val events = mutableListOf<String>()
        applyAppearanceLanguage(32, "ja", { events += "locales:$it" },
            { events += "channels" }, { events += "recreate" })
        assertEquals(listOf("channels", "recreate"), events)
    }
    @Test fun missingLocaleManagerAndNonActivityRemainNoOpsAtTheirBoundaries() {
        var channels = 0
        applyAppearanceLanguage(35, "", {}, { channels++ }, {})
        assertEquals(0, channels)
        applyAppearanceLanguage(30, "", {}, { channels++ }, {})
        assertEquals(1, channels)
    }
    @Test fun localeFailurePropagatesWithoutInventedRecovery() {
        val failure = IllegalStateException("fixture")
        val caught = runCatching {
            applyAppearanceLanguage(33, "ja", { throw failure }, { fail("channels") }, { fail("recreate") })
        }.exceptionOrNull()
        assertSame(failure, caught)
    }
}
