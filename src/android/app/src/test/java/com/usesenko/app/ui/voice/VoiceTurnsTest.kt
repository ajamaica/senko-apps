package com.usesenko.app.ui.voice

import java.util.Locale
import org.junit.Assert.*
import org.junit.Test

class VoiceTurnsTest {
    @Test fun eachSideTranslatesIntoTheOtherLanguage() {
        assertEquals("ja-JP" to "es-ES", VoiceConversation.languages(SIDE_A, "ja-JP", "es-ES"))
        assertEquals("es-ES" to "ja-JP", VoiceConversation.languages(SIDE_B, "ja-JP", "es-ES"))
        assertEquals(SIDE_B, VoiceConversation.other(SIDE_A))
        assertEquals(SIDE_A, VoiceConversation.other(SIDE_B))
    }

    @Test fun confidentOtherLanguageSwitchesTheSpeaker() {
        assertEquals(SIDE_B, VoiceConversation.spokenSide(SIDE_A, "es", 0.93f, "ja-JP", "es-ES"))
        assertEquals(SIDE_A, VoiceConversation.spokenSide(SIDE_B, "ja", 0.85f, "ja-JP", "es-ES"))
    }

    @Test fun unsureOrUnrelatedLanguageKeepsTheListeningSide() {
        assertEquals(SIDE_A, VoiceConversation.spokenSide(SIDE_A, "es", 0.8f, "ja-JP", "es-ES"))
        assertEquals(SIDE_A, VoiceConversation.spokenSide(SIDE_A, "fr", 0.99f, "ja-JP", "es-ES"))
        assertEquals(SIDE_A, VoiceConversation.spokenSide(SIDE_A, null, 0f, "ja-JP", "es-ES"))
        assertEquals(SIDE_A, VoiceConversation.spokenSide(SIDE_A, "ja", 0.99f, "ja-JP", "es-ES"))
    }

    @Test fun regionalVariantsOfTheSameLanguageNeverSwitch() {
        assertEquals(SIDE_A, VoiceConversation.spokenSide(SIDE_A, "es", 0.99f, "es-MX", "es-ES"))
    }

    @Test fun exportListsSourceAndTranslationPerTurn() {
        val turns = listOf(
            VoiceTurn(1, SIDE_A, "ja-JP", "es-ES", "こんにちは", "Hola"),
            VoiceTurn(2, SIDE_B, "es-ES", "ja-JP", "¿Qué tal?", null, TurnState.FAILED),
            VoiceTurn(3, SIDE_B, "es-ES", "ja-JP", "  ", "skipped"),
        )
        val names = mapOf("ja-JP" to "Japanese", "es-ES" to "Spanish")
        assertEquals("Japanese: こんにちは\nSpanish: Hola\n\nSpanish: ¿Qué tal?", VoiceConversation.export(turns, { names.getValue(it) }))
    }

    @Test fun senkoExportUsesSpeakerLabels() {
        val turns = listOf(VoiceTurn(1, SIDE_A, "en-US", null, "Set a timer"), VoiceTurn(2, SIDE_B, "en-US", null, "Done."))
        assertEquals("You: Set a timer\n\nSenko: Done.",
            VoiceConversation.export(turns, { it }) { if (it == SIDE_A) "You" else "Senko" })
    }

    @Test fun placeholdersSpeakTheBubbleLanguage() {
        assertEquals("テキストを入力", VoicePlaceholders.enterText("ja-JP"))
        assertEquals("Introducir texto", VoicePlaceholders.enterText("es-MX"))
        assertEquals("输入文本", VoicePlaceholders.enterText("zh-CN"))
        assertEquals("輸入文字", VoicePlaceholders.enterText("zh-TW"))
        assertEquals("輸入文字", VoicePlaceholders.enterText("zh-Hant"))
        assertEquals("Masukkan teks", VoicePlaceholders.enterText("in-ID"))
        assertEquals("Ingiza maandishi", VoicePlaceholders.enterText("sw-KE"))
        assertNull(VoicePlaceholders.enterText("xx-YY"))
    }

    @Test fun catalogKeepsSpeechLocalesThatCanBeTranslated() {
        val list = VoiceLanguageCatalog.build(listOf("es-ES", "es-MX", "xx-YY", "ja-JP"), setOf("es", "ja", "fr"), listOf("es-ES", "fr-FR"))
        assertEquals(listOf("es-ES", "es-MX", "ja-JP", "fr-FR"), list)
    }

    @Test fun catalogAddsTranslatableLanguagesTheRecognizerMissed() {
        assertEquals(listOf("en-US", "de", "it"), VoiceLanguageCatalog.build(listOf("en-US"), setOf("en", "it", "de")))
        assertEquals(listOf("en", "ja"), VoiceLanguageCatalog.build(emptyList(), setOf("ja", "en")))
    }

    @Test fun legacyJavaCodesMapToTranslateCodes() {
        assertEquals("he", VoiceLanguageCatalog.translateCode("iw-IL"))
        assertEquals("id", VoiceLanguageCatalog.translateCode("in-ID"))
        assertEquals("es", VoiceLanguageCatalog.translateCode("es-419"))
    }

    @Test fun labelsShowRegionOnlyWhenNeeded() {
        val all = listOf("ja-JP", "es-ES", "es-MX")
        assertEquals("Japanese", VoiceLanguageCatalog.label("ja-JP", all, Locale.ENGLISH))
        assertEquals("Spanish (Spain)", VoiceLanguageCatalog.label("es-ES", all, Locale.ENGLISH))
        assertEquals("Spanish (Mexico)", VoiceLanguageCatalog.label("es-MX", all, Locale.ENGLISH))
    }

    @Test fun searchMatchesEnglishNativeAndTagNames() {
        assertTrue(VoiceLanguageCatalog.matches("ja-JP", "jap", "Japanese"))
        assertTrue(VoiceLanguageCatalog.matches("ja-JP", "日本", "Japanese"))
        assertTrue(VoiceLanguageCatalog.matches("es-MX", "es-mx", "Spanish (Mexico)"))
        assertTrue(VoiceLanguageCatalog.matches("de-DE", "  ", "German"))
        assertFalse(VoiceLanguageCatalog.matches("de-DE", "fren", "German"))
    }
}
