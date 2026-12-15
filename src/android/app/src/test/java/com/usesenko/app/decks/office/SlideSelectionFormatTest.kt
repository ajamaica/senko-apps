package com.usesenko.app.decks.office

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** SlideSelectionFormat against src/shared/decks/ui/selection-cases.json, as iOS SlideSelectionFormatTests. */
class SlideSelectionFormatTest {
    private val root = JSONObject(
        listOf(File("../../shared/decks/ui/selection-cases.json"), File("../../../shared/decks/ui/selection-cases.json"))
            .firstOrNull { it.isFile }?.readText()
            ?: error("selection-cases.json not found under ../../shared or ../../../shared (cwd ${File(".").absolutePath})"),
    )

    private fun JSONObject.nullableString(key: String): String? = if (isNull(key)) null else getString(key)
    private fun JSONObject.nullableDouble(key: String): Double? = if (isNull(key)) null else getDouble(key)
    private fun JSONArray.strings() = List(length()) { getString(it) }

    @Test fun sharedCases() {
        val cases = root.getJSONArray("cases")
        assertTrue(cases.length() >= 27)
        for (i in 0 until cases.length()) {
            val c = cases.getJSONObject(i)
            val name = c.getString("name")
            val f = SlideSelectionFormat.of(c.getJSONObject("state"), c.optJSONObject("format"))
            val e = c.getJSONObject("expect")
            assertEquals(name, e.getString("kind"), f.kind.value)
            assertEquals(name, e.nullableString("context"), f.context?.value)
            assertEquals(name, e.getJSONArray("phoneTabs").strings(), f.phoneTabs.map { it.tag })
            assertEquals(name, e.getString("phoneTab"), f.phoneTab.tag)
            assertEquals(name, e.getBoolean("editingText"), f.editingText)
            assertEquals(name, e.nullableString("font"), f.font)
            assertEquals(name, e.nullableDouble("size"), f.size)
            assertEquals(name, listOf("bold", "italic", "underline", "strike").map(e::getBoolean), listOf(f.bold, f.italic, f.underline, f.strike))
            assertEquals(name, e.nullableString("align"), f.align?.value)
            assertEquals(name, listOf(e.getBoolean("bullets"), e.getBoolean("numbering")), listOf(f.bullets, f.numbering))
            assertEquals(name, e.nullableString("fill"), f.fill)
        }
    }

    @Test fun resolveKeepsAnExistingTabElseTheFirst() {
        assertEquals(SlidesFormatTab.SHAPE, SlidesFormatTab.resolve(SlidesFormatTab.SHAPE, listOf(SlidesFormatTab.TEXT, SlidesFormatTab.SHAPE)))
        assertEquals(SlidesFormatTab.PICTURE, SlidesFormatTab.resolve(SlidesFormatTab.SHAPE, listOf(SlidesFormatTab.PICTURE, SlidesFormatTab.ARRANGE)))
        assertEquals(SlidesFormatTab.SLIDE, SlidesFormatTab.resolve(null, listOf(SlidesFormatTab.SLIDE, SlidesFormatTab.DESIGN)))
        assertEquals("slides.format.tab.text", SlidesFormatTab.TEXT.testTag)
    }
}
