package com.usesenko.app.ui.chat.blocks.clock

import com.usesenko.app.ui.chat.blocks.RichBlockRegistry
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Test
import java.io.File
import java.time.Instant
import java.time.ZoneId
import java.time.ZoneOffset

/** Shared fixtures: src/shared/blocks/clock/fixtures (iOS: ClockBlockTests). */
class ClockBlockTest {
    private fun fixture(name: String): String {
        val path = "shared/blocks/clock/fixtures/$name"
        return File("../../$path").takeIf { it.exists() }?.readText() ?: File("../../../$path").readText()
    }

    private fun JSONObject.str(key: String): String? = if (isNull(key)) null else getString(key)

    @Test fun fixtureCases() {
        val cases = JSONObject(fixture("cases.json")).getJSONArray("cases")
        for (i in 0 until cases.length()) {
            val c = cases.getJSONObject(i)
            val name = c.getString("name")
            val b = ClockBlock.parse(c.getString("body"))
            val e = c.optJSONObject("expect")
            if (e == null) { assertNull(name, b); continue }
            requireNotNull(b) { name }
            assertEquals(name, e.str("title"), b.title)
            val places = e.getJSONArray("places")
            assertEquals(name, places.length(), b.places.size)
            for (p in 0 until places.length()) {
                val ep = places.getJSONObject(p)
                assertEquals("$name #$p", ep.str("tz"), b.places[p].zoneId)
                assertEquals("$name #$p", ep.str("label"), b.places[p].label)
                assertEquals("$name #$p", ep.str("display"), b.places[p].displayLabel)
            }
        }
    }

    @Test fun offsetCases() {
        val cases = JSONObject(fixture("offset_cases.json")).getJSONArray("cases")
        for (i in 0 until cases.length()) {
            val c = cases.getJSONArray(i)
            assertEquals("minutes ${c.getInt(0)}", if (c.isNull(1)) null else c.getString(1), ClockCardModel.offsetText(c.getInt(0)))
        }
    }

    @Test fun dayCases() {
        val cases = JSONObject(fixture("day_cases.json")).getJSONArray("cases")
        for (i in 0 until cases.length()) {
            val c = cases.getJSONArray(i)
            val now = Instant.parse(c.getString(0))
            assertEquals(c.toString(), c.getInt(3), ClockCardModel.dayDelta(ZoneId.of(c.getString(2)), ZoneId.of(c.getString(1)), now))
        }
    }

    @Test fun zonesAndOffsets() {
        val now = Instant.parse("2026-01-15T12:00:00Z")
        val tokyo = ClockPlace("Asia/Tokyo", null).zone(ZoneOffset.UTC)
        assertEquals(540, ClockCardModel.offsetMinutes(tokyo, ZoneOffset.UTC, now))
        assertEquals(ZoneOffset.UTC, ClockPlace("GMT", null).zone(ZoneId.of("Asia/Tokyo")))
        val device = ZoneId.of("Europe/Madrid")
        assertEquals(device, ClockPlace(null, null).zone(device))
        assertEquals(28 + 44 * 2 + 12, ClockCardModel.cardHeightDp(ClockBlock("T", listOf(ClockPlace(null, null), ClockPlace("UTC", null)))))
        assertEquals(44 + 12, ClockCardModel.cardHeightDp(ClockBlock(null, listOf(ClockPlace(null, null)))))
    }

    @Test fun registered() {
        assertSame(ClockBlockRenderer, RichBlockRegistry.renderer("clock"))
    }
}
