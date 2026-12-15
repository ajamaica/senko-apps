package com.usesenko.app.ui.chat.blocks.table

import com.usesenko.app.ui.chat.blocks.RichBlockRegistry
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** Shared fixtures: src/shared/blocks/table/fixtures (iOS: TableBlockTests). */
class TableBlockTest {
    private fun fixture(name: String): String {
        val path = "shared/blocks/table/fixtures/$name"
        return File("../../$path").takeIf { it.exists() }?.readText() ?: File("../../../$path").readText()
    }

    private fun JSONArray.strings(): List<String> = (0 until length()).map { getString(it) }

    @Test fun fixtureCases() {
        val cases = JSONObject(fixture("cases.json")).getJSONArray("cases")
        for (i in 0 until cases.length()) {
            val c = cases.getJSONObject(i)
            val name = c.getString("name")
            val b = TableBlock.parse(c.getString("body"))
            val e = c.optJSONObject("expect")
            if (e == null) { assertNull(name, b); continue }
            requireNotNull(b) { name }
            assertEquals(name, if (e.isNull("title")) null else e.getString("title"), b.title)
            assertEquals(name, e.getJSONArray("columns").strings(), b.columns)
            val rows = e.getJSONArray("rows")
            assertEquals(name, (0 until rows.length()).map { rows.getJSONArray(it).strings() }, b.rows)
            assertEquals(name, if (e.isNull("highlight")) null else e.getInt("highlight"), b.highlight)
        }
    }

    @Test fun numberCases() {
        // Parse the numbers from the raw text so each literal reaches the parser exactly as a block would.
        val raw = fixture("number_cases.json")
        val cases = JSONObject(raw).getJSONArray("cases")
        for (i in 0 until cases.length()) {
            val c = cases.getJSONArray(i)
            val n = (c.get(0) as Number).toDouble()
            assertEquals("number $n", c.getString(1), TableBlock.numberText(n))
        }
    }

    @Test fun inlineLayout() {
        val small = TableBlock.parse("""{"columns":["A","B"],"rows":[["1","2"]]}""")!!
        assertFalse(TableCardModel.hasMore(small))
        assertEquals(32 + 28 * 2 + 8, TableCardModel.cardHeightDp(small))
        val wide = TableBlock.parse("""{"columns":["A","B","C","D","E"],"rows":[["1"],["2"],["3"],["4"],["5"],["6"]]}""")!!
        assertTrue(TableCardModel.hasMore(wide))
        assertEquals(4, TableCardModel.inlineColumns(wide))
        assertEquals(5, TableCardModel.inlineRows(wide))
        assertEquals(32 + 28 * 6 + 28 + 8, TableCardModel.cardHeightDp(wide))
    }

    @Test fun registered() {
        assertSame(TableBlockRenderer, RichBlockRegistry.renderer("TABLE"))
    }
}
