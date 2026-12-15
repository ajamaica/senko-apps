package com.usesenko.app.ui.chat.blocks.receipt

import com.usesenko.app.ui.chat.blocks.RichBlockRegistry
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Test
import java.io.File

/** Shared fixtures: src/shared/blocks/receipt/fixtures (iOS: ReceiptBlockTests). */
class ReceiptBlockTest {
    private fun fixture(name: String): String {
        val path = "shared/blocks/receipt/fixtures/$name"
        return File("../../$path").takeIf { it.exists() }?.readText() ?: File("../../../$path").readText()
    }

    @Test fun fixtureCases() {
        val cases = JSONObject(fixture("cases.json")).getJSONArray("cases")
        for (i in 0 until cases.length()) {
            val c = cases.getJSONObject(i)
            val name = c.getString("name")
            val b = ReceiptBlock.parse(c.getString("body"))
            val e = c.optJSONObject("expect")
            if (e == null) { assertNull(name, b); continue }
            requireNotNull(b) { name }
            assertEquals(name, if (e.isNull("title")) null else e.getString("title"), b.title)
            assertEquals(name, if (e.isNull("currency")) null else e.getString("currency"), b.currency)
            assertEquals(name, e.getInt("decimals"), b.decimals)
            val items = e.getJSONArray("items")
            assertEquals(name, items.length(), b.items.size)
            for (k in 0 until items.length()) {
                val it = items.getJSONArray(k)
                val item = b.items[k]
                assertEquals("$name #$k", it.getString(0), item.name)
                assertEquals("$name #$k", it.getLong(1), item.qtyMilli)
                assertEquals("$name #$k", it.getLong(2), item.priceMinor)
                assertEquals("$name #$k", it.getLong(3), item.line)
            }
            assertEquals(name, if (e.isNull("tax_h")) null else e.getLong("tax_h"), b.taxHundredths)
            assertEquals(name, e.getBoolean("tax_included"), b.taxIncluded)
            assertEquals(name, e.getLong("tip_h"), b.tipHundredths)
            assertEquals(name, e.getInt("split"), b.split)
            val t = ReceiptMath.totals(b)
            assertEquals(name, ReceiptTotals(e.getLong("subtotal"), e.getLong("tax"), e.getLong("tip"), e.getLong("total"), e.getLong("each")), t)
            val adjust = e.getJSONArray("adjust")
            for (k in 0 until adjust.length()) {
                val a = adjust.getJSONArray(k)
                val at = ReceiptMath.totals(b, a.getLong(0), a.getInt(1))
                assertEquals("$name adjust #$k", listOf(a.getLong(2), a.getLong(3), a.getLong(4)), listOf(at.tip, at.total, at.each))
            }
        }
    }

    @Test fun divCases() {
        val cases = JSONObject(fixture("div_cases.json")).getJSONArray("cases")
        for (i in 0 until cases.length()) {
            val c = cases.getJSONArray(i)
            assertEquals(c.toString(), c.getLong(2), ReceiptMath.div(c.getLong(0), c.getLong(1)))
        }
    }

    @Test fun scaledCases() {
        val cases = JSONObject(fixture("scaled_cases.json")).getJSONArray("cases")
        for (i in 0 until cases.length()) {
            val c = cases.getJSONArray(i)
            assertEquals(c.toString(), c.getLong(2), ReceiptMath.scaled((c.get(0) as Number).toDouble(), c.getInt(1)))
        }
    }

    @Test fun displayHelpers() {
        val b = ReceiptBlock.parse("""{"items":[{"name":"A","price":1}],"tip_percent":12.5,"tax_percent":8.25}""")!!
        assertEquals(listOf(0L, 1000L, 1250L, 1500L, 1800L, 2000L), ReceiptCardModel.tipChoices(b))
        assertEquals(listOf(0L, 1000L, 1500L, 1800L, 2000L), ReceiptCardModel.tipChoices(b.copy(tipHundredths = 1500)))
        assertEquals("8.25%", ReceiptCardModel.percentText(825))
        assertEquals("16%", ReceiptCardModel.percentText(1600))
        assertEquals("0%", ReceiptCardModel.percentText(0))
        assertEquals(null, ReceiptCardModel.qtyText(1000))
        assertEquals("1.25", ReceiptCardModel.qtyText(1250))
        assertEquals("2", ReceiptCardModel.qtyText(2000))
        assertEquals(12 + 32 + 22 + 8 + 20 + 20 + 36 + 28 + 36, ReceiptCardModel.cardHeightDp(b))
    }

    @Test fun registered() {
        assertSame(ReceiptBlockRenderer, RichBlockRegistry.renderer("receipt"))
    }
}
