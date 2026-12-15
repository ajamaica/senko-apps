package com.usesenko.app.ui.chat.blocks.trip

import com.usesenko.app.ui.chat.blocks.RichBlockRegistry
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Test
import java.io.File
import java.time.LocalDate

/** Shared fixtures: src/shared/blocks/trip/fixtures (iOS: TripBlockTests). */
class TripBlockTest {
    private fun fixture(name: String): String {
        val path = "shared/blocks/trip/fixtures/$name"
        return File("../../$path").takeIf { it.exists() }?.readText() ?: File("../../../$path").readText()
    }

    private fun JSONObject.str(key: String): String? = if (isNull(key)) null else getString(key)
    private fun JSONArray.str(i: Int): String? = if (isNull(i)) null else getString(i)

    @Test fun fixtureCases() {
        val cases = JSONObject(fixture("cases.json")).getJSONArray("cases")
        for (i in 0 until cases.length()) {
            val c = cases.getJSONObject(i)
            val name = c.getString("name")
            val b = TripBlock.parse(c.getString("body"))
            val e = c.optJSONObject("expect")
            if (e == null) { assertNull(name, b); continue }
            requireNotNull(b) { name }
            assertEquals(name, e.str("title"), b.title)
            val days = e.getJSONArray("days")
            assertEquals(name, days.length(), b.days.size)
            for (d in 0 until days.length()) {
                val ed = days.getJSONObject(d)
                val day = b.days[d]
                assertEquals("$name day $d", LocalDate.parse(ed.getString("date")), day.date)
                assertEquals("$name day $d", ed.str("label"), day.label)
                val items = ed.getJSONArray("items")
                assertEquals("$name day $d", (0 until items.length()).map { k -> items.getJSONArray(k).let { v -> (0 until 7).map { v.str(it) } } },
                    day.items.map { listOf(it.kind.wire, it.time, it.end, it.title, it.detail, it.address, it.url) })
            }
            val first = b.days.flatMap { it.items }.firstOrNull { it.address != null }
            assertEquals(name, e.str("maps_android"), first?.mapsUrl)
        }
    }

    @Test fun shownDayCases() {
        val cases = JSONObject(fixture("shown_day_cases.json")).getJSONArray("cases")
        for (i in 0 until cases.length()) {
            val c = cases.getJSONArray(i)
            val dates = c.getJSONArray(1).let { a -> (0 until a.length()).map { LocalDate.parse(a.getString(it)) } }
            assertEquals(c.toString(), c.getInt(2), TripCardModel.shownDay(dates, LocalDate.parse(c.getString(0))))
        }
    }

    @Test fun layout() {
        val b = TripBlock.parse("""{"days":[{"date":"2026-10-24","items":[{"title":"a","time":"07:45","end":"09:00"},{"title":"b"}]},{"date":"2026-10-25","items":[{"title":"c"}]}]}""")!!
        assertEquals(2, TripCardModel.rows(b))
        assertEquals(12 + 44 + 22 + 26 * 2, TripCardModel.bodyHeightDp(b))
        assertEquals(3, b.itemCount)
        assertEquals("07:45–09:00", b.days[0].items[0].timeRange)
        assertEquals(null, b.days[0].items[1].timeRange)
    }

    @Test fun registered() {
        assertSame(TripBlockRenderer, RichBlockRegistry.renderer("trip"))
    }
}
