package com.usesenko.app.browser

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Which fields' values a page read leaves out. The JVM has no JavaScript engine, so this reads the lists and patterns out of
 * `FIELD_RULES` and applies them to (type, autocomplete, name, id). The script itself runs on iOS (BrowserPageScriptTests;
 * BrowserScriptsParityTest keeps the two the same) and in a real WebView in BrowserFormScriptTest.
 */
class BrowserFieldRulesTest {
    private val rules = BrowserUseJS.FIELD_RULES

    private fun list(name: String): List<String> =
        Regex("""var $name = \[(.*?)];""").find(rules)!!.groupValues[1].split(",").map { it.trim().trim('\'') }

    private fun pattern(name: String): Regex =
        Regex(Regex("""var $name = /(.+)/i;""").find(rules)!!.groupValues[1], RegexOption.IGNORE_CASE)

    private fun hidden(type: String, autocomplete: String = "", name: String = "", id: String = ""): Boolean {
        val tokens = autocomplete.lowercase().split(Regex("""\s+"""))
        fun named(pattern: Regex) = pattern.containsMatchIn(name) || pattern.containsMatchIn(id)
        if (type in list("BUTTON_TYPES")) return false
        return type == "password" || tokens.any { it in list("PASSWORD_TOKENS") || it.startsWith("cc-") } ||
            (type == "text" && named(pattern("PASSWORD_NAMES"))) || named(pattern("CARD_NAMES"))
    }

    @Test fun cardAndPasswordFieldsAreHidden() {
        assertTrue(hidden("password"))
        assertTrue(hidden("text", autocomplete = "current-password"))
        assertTrue(hidden("text", autocomplete = "section-a new-password"))
        assertTrue(hidden("text", autocomplete = "one-time-code"))
        assertTrue(hidden("tel", autocomplete = "cc-number"))
        for (name in listOf("cardnumber", "ccnum", "cc-num", "cvc", "cvv", "csc", "exp-month", "exp_year", "expYear", "expdate",
            "expiration", "card_expiry", "Security_Code", "securityCode", "security code")) {
            assertTrue(name, hidden("text", name = name))
            assertTrue(name, hidden("tel", id = name))
        }
        assertTrue("a password shown as text", hidden("text", name = "user[password]"))
        assertTrue("a password shown as text", hidden("text", id = "login-pwd"))
    }

    @Test fun otherFieldsAreNot() {
        assertFalse(hidden("text", name = "q"))
        assertFalse(hidden("email", name = "email", autocomplete = "email"))
        assertFalse(hidden("email", id = "forgot-password-email"))
        assertFalse(hidden("text", name = "experience"))
        assertFalse("a button's value is its label", hidden("submit", name = "pay-by-card"))
    }

    /** The snapshot reads a field's value in one place only, through the shared rule. */
    @Test fun theSnapshotReadsValuesThroughTheRule() {
        val script = BrowserUseJS.getBackbone(5)
        assertTrue(script.contains(BrowserUseJS.FIELD_RULES))
        assertTrue(script.contains("var value = readableValue(element);"))
        assertFalse(script.contains("element.value"))
        assertEquals(1, Regex("""\bfunction isPassword\(""").findAll(BrowserUseJS.fillFormScript(emptyList())).count())
    }
}
