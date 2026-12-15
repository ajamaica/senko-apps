package com.usesenko.app.browser

import org.junit.Assert.*
import org.junit.Test

class CookieSameSiteTest {
    @Test fun preservesPolicyAndExportAliases() {
        assertEquals("; SameSite=Strict", CookieSameSite.attribute("STRICT", false))
        assertEquals("; SameSite=Lax", CookieSameSite.attribute(" lax ", false))
        assertEquals("; SameSite=None", CookieSameSite.attribute("None", true))
        assertEquals("; SameSite=None", CookieSameSite.attribute("no_restriction", true))
        assertEquals("", CookieSameSite.attribute(null, false))
        assertEquals("", CookieSameSite.attribute("unspecified", false))
    }
    @Test fun rejectsInsecureCrossSiteCookiesAndInvalidAttributes() {
        assertThrows(IllegalArgumentException::class.java) { CookieSameSite.attribute("None", false) }
        assertThrows(IllegalArgumentException::class.java) { CookieSameSite.attribute("Lax; Domain=attacker.test", true) }
    }
}
