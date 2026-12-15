package com.usesenko.app.ui.settings

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The Android catalog leaves out skills whose compatibility says they only run on iOS. */
class SkillCatalogPlatformTest {

    @Test
    fun `ios-only marks are recognised`() {
        assertTrue(isIosOnly("iOS only. Requires the built-in `apple-reminders` native command"))
        assertTrue(isIosOnly("  iOS-only; uses HealthKit"))
        assertTrue(isIosOnly("Senko iOS with apple-bluetooth; py3-pillow"))
    }

    @Test
    fun `other compatibility text is kept`() {
        assertFalse(isIosOnly(""))
        assertFalse(isIosOnly("Android-only; requires the Senko app (Android)"))
        assertFalse(isIosOnly("Python 3, pandoc; Alpine (iSH) / Termux (Android) / Debian"))
        assertFalse(isIosOnly("Works on iOS only when the runtime is installed, and on Android"))
    }

    @Test
    fun `decoding drops ios-only entries`() {
        val body = """{"skills":[
            {"id":"apple-reminders","name":"Apple reminders","description":"","compatibility":"iOS only.","sha256":"a"},
            {"id":"web-search","name":"Web search","description":"","compatibility":"browser_use tool required","sha256":"b"}
        ]}""".toByteArray()
        assertEquals(listOf("web-search"), decodeCatalog(body).map { it.id })
    }
}
