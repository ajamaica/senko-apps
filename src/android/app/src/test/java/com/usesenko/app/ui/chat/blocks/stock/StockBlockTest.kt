package com.usesenko.app.ui.chat.blocks.stock

import com.usesenko.app.ui.chat.blocks.RichBlockRegistry
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Test
import java.io.File

/** Shared fixtures: src/shared/blocks/stock/fixtures (iOS: StockBlockTests). */
class StockBlockTest {
    private fun fixture(name: String): String {
        val path = "shared/blocks/stock/fixtures/$name"
        return File("../../$path").takeIf { it.exists() }?.readText() ?: File("../../../$path").readText()
    }

    private fun JSONObject.str(key: String): String? = if (isNull(key)) null else getString(key)
    private fun JSONObject.dbl(key: String): Double? = if (isNull(key)) null else getDouble(key)

    @Test fun fixtureCases() {
        val cases = JSONObject(fixture("cases.json")).getJSONArray("cases")
        for (i in 0 until cases.length()) {
            val c = cases.getJSONObject(i)
            val name = c.getString("name")
            val b = StockBlock.parse(c.getString("body"))
            val e = c.optJSONObject("expect")
            if (e == null) { assertNull(name, b); continue }
            requireNotNull(b) { name }
            assertEquals(name, e.getString("kind"), b.kind.wire)
            assertEquals(name, e.getString("symbol"), b.symbol)
            assertEquals(name, e.str("name"), b.name)
            assertEquals(name, e.str("exchange"), b.exchange)
            assertEquals(name, e.str("currency"), b.currency)
            assertEquals(name, e.str("range"), b.range)
            assertEquals(name, e.str("market"), b.market?.wire)
            assertEquals(name, e.str("source_url"), b.sourceUrl)
            assertEquals(name, e.getDouble("price"), b.price, 0.0)
            assertEquals(name, e.dbl("change"), b.change)
            assertEquals(name, e.dbl("change_percent"), b.changePercent)
            assertEquals(name, e.getLong("checked_at_ms"), b.checkedAt.toEpochMilli())
            val points = e.getJSONArray("points")
            assertEquals(name, (0 until points.length()).map { points.getJSONArray(it).let { p -> p.getLong(0) to p.getDouble(1) } },
                b.points.map { it.time.toEpochMilli() to it.value })
            val stats = e.getJSONArray("stats")
            assertEquals(name, (0 until stats.length()).map { stats.getJSONArray(it).let { s -> s.getString(0) to s.getString(1) } }, b.stats)
            assertEquals(name, e.getString("direction"), b.direction.wire)
            assertEquals(name, e.getInt("decimals"), b.decimals)
            assertEquals(name, e.getString("refresh"), b.refreshPrompt)
        }
    }

    @Test fun chartAndHeight() {
        val one = StockBlock.parse("""{"symbol":"X","price":1,"checked_at":"2026-10-12T12:00:00Z","points":[["2026-10-12T12:00:00Z",1]]}""")!!
        assertEquals(12 + 36 + 34 + 20 + 16, StockCardModel.bodyHeightDp(one))
        val two = StockBlock.parse("""{"symbol":"X","price":1,"checked_at":"2026-10-12T12:00:00Z","points":[["2026-10-12T11:00:00Z",2],["2026-10-12T12:00:00Z",4],["2026-10-12T12:30:00Z",3]]}""")!!
        assertEquals(12 + 36 + 34 + 20 + 48 + 16, StockCardModel.bodyHeightDp(two))
        assertEquals(listOf(0.0, 1.0, 0.5), StockCardModel.normalized(two))
        val flat = two.copy(points = two.points.map { it.copy(value = 7.0) })
        assertEquals(listOf(0.5, 0.5, 0.5), StockCardModel.normalized(flat))
    }

    @Test fun registered() {
        assertSame(StockBlockRenderer, RichBlockRegistry.renderer("stock"))
    }
}
