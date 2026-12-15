package com.usesenko.app.ui.chat.blocks.sense

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.time.ZoneId
import java.time.ZoneOffset
import java.util.Locale

class SenseBlockTest {
    private val utc: ZoneId = ZoneOffset.UTC

    private fun fixture(name: String): String {
        val path = "shared/blocks/sense/fixtures/$name"
        return (File("../../$path").takeIf { it.exists() } ?: File("../../../$path")).readText()
    }

    @Test fun validFixture() {
        val block = SenseBlock.parse(fixture("valid.json"), utc)!!
        assertEquals(1791662700000L, block.timeMs)
        assertEquals("walking", block.activity)
        assertEquals("moving", block.motion)
        assertEquals("portrait", block.orientation)
        assertEquals(182, block.headingDeg)
        assertEquals(781.4, block.pressureHpa!!, 0.0)
        assertEquals(2241.0, block.altitudeM!!, 0.0)
        assertEquals(320.0, block.lightLux!!, 0.0)
        assertEquals("near", block.proximity)
        assertEquals(SenseReading.values().toList(), block.readings)
        assertEquals(
            listOf(SenseReading.ACTIVITY, SenseReading.MOTION, SenseReading.ORIENTATION, SenseReading.HEADING),
            SenseCardLayout.tiles(block),
        )
    }

    @Test fun invalidFixtures() {
        for (name in listOf("partial.txt", "malformed.json", "future_version.json", "oversize.json")) {
            assertNull(name, SenseBlock.parse(fixture(name), utc))
        }
        assertTrue(fixture("oversize.json").toByteArray().size > SenseBlock.MAX_BYTES)
    }

    @Test fun atLimitFixtureIsExactlyMaxBytesAndValid() {
        val body = fixture("at_limit.json")
        assertEquals(SenseBlock.MAX_BYTES, body.toByteArray().size)
        assertEquals("near", SenseBlock.parse(body, utc)?.proximity)
        assertNull(SenseBlock.parse("$body ", utc))
    }

    @Test fun sharedCases() {
        val cases = JSONObject(fixture("cases.json")).getJSONArray("cases")
        assertEquals(27, cases.length())
        for (i in 0 until cases.length()) {
            val c = cases.getJSONObject(i)
            val name = c.getString("name")
            val block = SenseBlock.parse(c.get("block").toString(), utc)
            assertEquals(name, c.getBoolean("valid"), block != null)
            if (block == null) continue
            assertEquals(name, c.getLong("time_ms"), block.timeMs)
            val e = c.getJSONObject("expect")
            fun str(k: String) = e.opt(k) as? String
            fun num(k: String) = (e.opt(k) as? Number)?.toDouble()
            assertEquals(name, str("activity"), block.activity)
            assertEquals(name, str("motion"), block.motion)
            assertEquals(name, str("orientation"), block.orientation)
            assertEquals(name, num("heading_deg"), block.headingDeg?.toDouble())
            assertEquals(name, num("pressure_hpa"), block.pressureHpa)
            assertEquals(name, num("altitude_m"), block.altitudeM)
            assertEquals(name, num("light_lux"), block.lightLux)
            assertEquals(name, str("proximity"), block.proximity)
        }
    }

    @Test fun classification() {
        val root = JSONObject(fixture("classify.json"))
        val orientation = root.getJSONArray("orientation")
        for (i in 0 until orientation.length()) {
            val c = orientation.getJSONArray(i)
            val v = c.getJSONArray(0)
            assertEquals("orientation $v", c.opt(1) as? String,
                SenseBlock.orientation(v.getDouble(0), v.getDouble(1), v.getDouble(2)))
        }
        val motion = root.getJSONArray("motion")
        for (i in 0 until motion.length()) {
            val c = motion.getJSONArray(i)
            assertEquals("motion ${c.get(0)}", c.opt(1) as? String, SenseBlock.motion(c.getDouble(0)))
        }
        val compass = root.getJSONArray("compass")
        for (i in 0 until compass.length()) {
            val c = compass.getJSONArray(i)
            assertEquals("compass ${c.get(0)}", c.getString(1), SenseBlock.compassPoint(c.getDouble(0)))
        }
        assertNull(SenseBlock.orientation(Double.NaN, 0.0, 9.8))
        assertNull(SenseBlock.motion(Double.POSITIVE_INFINITY))
    }

    @Test fun producedBlockRoundTrips() {
        val block = SenseBlock(
            timeMs = 1791641100000L, motion = "still", orientation = "face_up", headingDeg = 0,
            pressureHpa = 1013.2, altitudeM = 1.0, lightLux = 12.0, proximity = "far",
        )
        val md = block.fencedMarkdown(ZoneId.of("America/Mexico_City"))
        assertTrue(md.startsWith("```sense\n") && md.endsWith("\n```"))
        val body = md.removePrefix("```sense\n").removeSuffix("\n```")
        assertTrue(body, body.contains("\"time\":\"2026-10-10T08:05:00-06:00\""))
        assertTrue(body, body.contains("\"altitude_m\":1") && !body.contains("\"altitude_m\":1.0"))
        assertTrue(body, body.contains("\"light_lux\":12") && !body.contains("\"light_lux\":12.0"))
        assertEquals(block, SenseBlock.parse(body, utc))
        assertEquals("2026-10-10T14:05:00Z", SenseBlock.formatTime(1791641100000L, utc))
    }

    @Test fun formatting() {
        val us = Locale.US
        val de = Locale.GERMANY
        assertEquals("7,352 ft", SenseFormat.altitude(2241.0, us))
        assertEquals("2.241 m", SenseFormat.altitude(2241.0, de))
        assertEquals("182° S", SenseFormat.heading(182, us))
        assertEquals("1,013 hPa", SenseFormat.pressure(1013.4, us))
        assertEquals("320 lx", SenseFormat.light(320.0, us))
        assertNotNull(SenseBlock.REFRESH_PROMPT)
        assertEquals("Refresh my sensor readings.", SenseBlock.REFRESH_PROMPT)
    }

    @Test fun altitudeHonoursMeasurementSystemOverride() {
        assertEquals("1 m", SenseFormat.altitude(1.0, Locale.forLanguageTag("en-US-u-ms-metric")))
        assertEquals("3 ft", SenseFormat.altitude(1.0, Locale.forLanguageTag("de-DE-u-ms-ussystem")))
        assertEquals("3 ft", SenseFormat.altitude(1.0, Locale.forLanguageTag("en-GB-u-ms-uksystem")))
    }

    @Suppress("unused") private fun JSONArray.strings() = (0 until length()).map { getString(it) }
}
