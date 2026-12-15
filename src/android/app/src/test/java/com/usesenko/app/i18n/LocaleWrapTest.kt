package com.usesenko.app.i18n

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.util.Locale

class LocaleWrapTest {
    @Test fun `pre-Tiramisu applies the saved language`() {
        assertEquals(Locale("ja"), LocaleWrap.resolveLocale(sdkInt = 31, savedCode = "ja"))
        assertEquals(Locale("de"), LocaleWrap.resolveLocale(sdkInt = 26, savedCode = "de"))
    }

    @Test fun `tagged codes keep script and region`() {
        assertEquals(Locale.forLanguageTag("zh-Hant"), LocaleWrap.resolveLocale(30, "zh-Hant"))
        assertEquals(Locale.forLanguageTag("pt-BR"), LocaleWrap.resolveLocale(30, "pt_BR"))
    }

    @Test fun `follow system and blank return null`() {
        assertNull(LocaleWrap.resolveLocale(30, ""))
        assertNull(LocaleWrap.resolveLocale(30, "  "))
        assertNull(LocaleWrap.resolveLocale(30, null))
    }

    @Test fun `Tiramisu and newer leave the context to LocaleManager`() {
        assertNull(LocaleWrap.resolveLocale(33, "ja"))
        assertNull(LocaleWrap.resolveLocale(35, "de"))
    }

    @Test fun `follow system on API 32 and older resolves to the system locale`() {
        val system = Locale.forLanguageTag("fr-FR")
        assertEquals(system, LocaleWrap.effectiveLocale(31, "", system))
        assertEquals(system, LocaleWrap.effectiveLocale(26, null, system))
    }

    @Test fun `saved language wins over the system locale`() {
        assertEquals(Locale("ja"), LocaleWrap.effectiveLocale(31, "ja", Locale.FRANCE))
    }

    @Test fun `API 33 and newer never overrides`() {
        assertNull(LocaleWrap.effectiveLocale(33, "", Locale.FRANCE))
        assertNull(LocaleWrap.effectiveLocale(34, "ja", Locale.FRANCE))
    }

    @Test fun `follow system keeps the whole system locale list in order`() {
        val system = listOf(Locale("ca"), Locale("es"))
        assertEquals(system, LocaleWrap.effectiveLocales(31, "", system))
    }

    @Test fun `saved language is a single-locale list and API 33 plus is null`() {
        assertEquals(listOf(Locale("ja")), LocaleWrap.effectiveLocales(31, "ja", listOf(Locale("ca"), Locale("es"))))
        assertNull(LocaleWrap.effectiveLocales(33, "", listOf(Locale("ca"))))
    }
}
