package com.usesenko.app.ui.chat

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Locale

class SpeechLocaleChoicesTest {
    private fun locale(tag: String) = Locale.forLanguageTag(tag)
    private fun tags(list: List<Locale>) = list.map { it.toLanguageTag() }

    @Test fun deviceLanguageComesFirstThenAlphabetical() {
        val supported = listOf("ja-JP", "fr-FR", "en-US", "de-DE", "en-GB").map(::locale)
        val choices = speechLocaleChoices(supported, locale("fr-FR"), Locale.US)
        // English (United Kingdom), English (United States), French, German, Japanese.
        assertEquals(listOf("en-GB", "en-US", "fr-FR", "de-DE", "ja-JP"), tags(choices))
    }

    @Test fun duplicateTagsAppearOnce() {
        val supported = listOf("en-US", "en-US", "es-MX", "es-MX").map(::locale)
        val choices = speechLocaleChoices(supported, locale("en-US"), Locale.US)
        assertEquals(listOf("en-US", "es-MX"), tags(choices))
        assertEquals(choices.size, tags(choices).toSet().size)
    }

    @Test fun currentLocaleIsOfferedWhenTheEngineOmitsIt() {
        val choices = speechLocaleChoices(listOf(locale("en-US")), locale("pt-BR"), Locale.US)
        assertEquals(listOf("en-US", "pt-BR"), tags(choices))
    }

    @Test fun engineWithNoLanguagesStaysEmpty() {
        assertTrue(speechLocaleChoices(emptyList(), locale("en-US"), Locale.US).isEmpty())
    }
}
