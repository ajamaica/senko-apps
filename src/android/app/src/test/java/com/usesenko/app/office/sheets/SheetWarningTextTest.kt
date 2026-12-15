package com.usesenko.app.office.sheets

import com.usesenko.app.R
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import javax.xml.parsers.DocumentBuilderFactory

/**
 * The warning summaries the screen shows by code (R5 wave 3) against src/shared/sheets/warnings.md: every code in its
 * tables has a string, and each string's English is the table's summary, so a translation never drifts from it.
 */
class SheetWarningTextTest {
    private fun shared(path: String): File =
        listOf(File("../../shared/sheets/$path"), File("../../../shared/sheets/$path")).first { it.isFile }

    /** (code, summary) for each row of warnings.md's tables. */
    private val table: List<Pair<String, String>> by lazy {
        val row = Regex("""^\| `([a-z0-9_]+)` \| (?:kept|dropped|changed) \| ([^|]+) \|""")
        shared("warnings.md").readLines().mapNotNull { row.find(it) }.map { it.groupValues[1] to it.groupValues[2].trim() }
    }

    /** values/strings_office.xml's English, by name (Android's escapes undone). */
    private val english: Map<String, String> by lazy {
        val file = listOf(File("src/main/res/values/strings_office.xml"), File("app/src/main/res/values/strings_office.xml")).first { it.isFile }
        val doc = DocumentBuilderFactory.newInstance().newDocumentBuilder().parse(file)
        val nodes = doc.getElementsByTagName("string")
        (0 until nodes.length).associate { i ->
            val node = nodes.item(i)
            node.attributes.getNamedItem("name").nodeValue to node.textContent.replace(Regex("""\\(.)"""), "$1")
        }
    }

    private val names: Map<Int, String> by lazy { R.string::class.java.fields.associate { it.getInt(null) to it.name } }

    @Test fun everyCodeOfTheTableHasASummaryString() {
        assertTrue("warnings.md's tables were read: ${table.size} rows", table.size > 100)
        val missing = table.map { it.first }.filter { SheetWarningText.summary(it) == null }
        assertEquals("codes with no string", emptyList<String>(), missing)
        val extra = SheetWarningText.SUMMARIES.keys - table.map { it.first }.toSet()
        assertEquals("codes warnings.md doesn't list", emptySet<String>(), extra)
    }

    @Test fun eachStringIsTheTablesSummaryInEnglish() {
        for ((code, summary) in table) {
            val name = names.getValue(SheetWarningText.summary(code)!!)
            assertEquals("$code ($name)", summary, english.getValue(name))
        }
    }

    @Test fun anUnknownCodeFallsBackToTheEnginesWords() {
        val items = listOf(SheetFiles.Listed("a_new_code", "Something new"), SheetFiles.Listed("charts", "Chart formatting"))
        val words = mapOf("charts" to "Diagrammformatierung")
        assertEquals(listOf("Something new", "Diagrammformatierung"), SheetFiles.shownText(items, words::get))
        assertEquals(null, SheetWarningText.summary("a_new_code"))
    }
}
