package com.usesenko.app.browser

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * The submit-intent, form, field, fill and Enter JavaScript is the same on both platforms (final review I3). Android's runs only
 * in instrumented tests, which CI compiles but doesn't run, so this JVM test pins it to iOS's, whose
 * BrowserFormScriptTests do run the fixture cases (src/shared/browser/fixtures/submit-intent-cases.json) in CI. It reads
 * the five `Shared` blocks from src/ios/SenkoBrowser/BrowserPageScripts.swift as Swift builds them: the closing `"""`
 * line's indentation stripped from every line, and the Swift `\\` escape read as `\`.
 */
class BrowserScriptsParityTest {
    private val swift: String = listOf(
        File("../../ios/SenkoBrowser/BrowserPageScripts.swift"),
        File("../../../ios/SenkoBrowser/BrowserPageScripts.swift"),
    ).first { it.isFile }.readText()

    /** The value of the Swift multi-line string literal `static let <name> = """ … """`. */
    private fun swiftBlock(name: String): String {
        val lines = swift.lines()
        val start = lines.indexOfFirst { it.trim() == "static let $name = \"\"\"" }
        assertTrue("Shared.$name is in BrowserPageScripts.swift", start >= 0)
        val end = (start + 1 until lines.size).first { lines[it].trim() == "\"\"\"" }
        val indent = lines[end].substringBefore("\"\"\"")
        val body = lines.subList(start + 1, end).map { line ->
            if (line.isBlank()) "" else {
                assertTrue("Shared.$name line is indented at least as its closing delimiter: $line", line.startsWith(indent))
                line.removePrefix(indent)
            }
        }
        val text = body.joinToString("\n")
        assertTrue("Shared.$name has no Swift interpolation", !text.contains("\\("))
        return text.replace("\\\\", "\\")
    }

    /** A Kotlin raw string as Kotlin builds it: the newlines right after the opening and before the closing `"""` dropped. */
    private fun kotlinBlock(raw: String): String = raw.removePrefix("\n").removeSuffix("\n")

    private fun same(name: String, kotlin: String) =
        assertEquals("BrowserUseJS.$name must match iOS's Shared.$name; change both together", swiftBlock(name), kotlinBlock(kotlin))

    @Test fun formRulesMatchIos() = same("formRules", BrowserUseJS.FORM_RULES)

    @Test fun fieldRulesMatchIos() = same("fieldRules", BrowserUseJS.FIELD_RULES)

    @Test fun fillRulesMatchIos() = same("fillRules", BrowserUseJS.FILL_RULES)

    @Test fun submitRulesMatchIos() = same("submitRules", BrowserUseJS.SUBMIT_RULES)

    @Test fun enterRulesMatchIos() = same("enterRules", BrowserUseJS.ENTER_RULES)

    /** The comparison really sees the regexes' backslashes, so a dropped one fails it. */
    @Test fun backslashesAreCompared() {
        assertTrue(BrowserUseJS.SUBMIT_RULES.contains("""/\bsearch\b|\bquery\b|^q$/i"""))
        assertTrue(swiftBlock("submitRules").contains("""/\bsearch\b|\bquery\b|^q$/i"""))
    }
}
