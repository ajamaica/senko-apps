package com.usesenko.app.ui.voice

import java.util.Locale
import org.junit.Assert.*
import org.junit.Test

class TranslateLanguageLabelTest {
    @Test fun nativePlaceholdersRespectRegionsScriptsAndLegacyTags() {
        mapOf("ja-JP" to "テキストを入力", "es_419" to "Introducir texto",
            "zh-TW" to "輸入文字", "zh-Hans-TW" to "输入文本", "zh_Hant_HK" to "輸入文字",
            "iw-IL" to "הזן טקסט", "sw-KE" to "Ingiza maandishi", "uk-UA" to "Введіть текст",
            "nb-NO" to "Skriv inn tekst").forEach { (tag, expected) ->
            assertEquals(tag, expected, VoicePlaceholders.enterText(tag))
        }
        assertNull(VoicePlaceholders.enterText("zz-ZZ"))
    }

    @Test fun everyOnDeviceTranslationLanguageHasANativePlaceholder() {
        val codes = "af sq ar be bg bn ca zh hr cs da nl en eo et fi fr gl ka de el gu ht he hi hu is id ga it ja kn ko lv lt mk ms mt mr no fa pl pt ro ru sk sl es sw sv tl ta te th tr uk ur vi cy"
        codes.split(" ").forEach { assertFalse(it, VoicePlaceholders.enterText(it).isNullOrBlank()) }
    }

    @Test fun regionalIdentityIsSeparateFromTheCompactTitle() {
        val us = TranslateLanguageLabel.forTag("en-US", Locale.ENGLISH)
        val uk = TranslateLanguageLabel.forTag("en-GB", Locale.ENGLISH)
        assertEquals("English", us.title)
        assertEquals(us.title, uk.title)
        assertEquals("United States", us.detail)
        assertEquals("United Kingdom", uk.detail)
        val spanish = TranslateLanguageLabel.forTag("es-419", Locale.ENGLISH)
        assertEquals("Spanish", spanish.title)
        assertTrue(spanish.detail!!.contains("Latin America"))
    }

    @Test fun displayLocaleAndExplicitScriptsArePreserved() {
        val spanish = TranslateLanguageLabel.forTag("en-US", Locale.forLanguageTag("es"))
        assertEquals("Inglés", spanish.title)
        assertEquals("Estados Unidos", spanish.detail)
        val chinese = TranslateLanguageLabel.forTag("zh-Hant-TW", Locale.ENGLISH)
        assertEquals("Chinese", chinese.title)
        assertEquals("Traditional, Taiwan", chinese.detail)
        assertNull(TranslateLanguageLabel.forTag("ja", Locale.ENGLISH).detail)
    }
}
