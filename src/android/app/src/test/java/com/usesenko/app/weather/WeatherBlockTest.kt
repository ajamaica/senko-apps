package com.usesenko.app.weather

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.ZoneOffset

class WeatherBlockTest {
    companion object {
        private val utc = ZoneOffset.UTC

        /** Fixture bodies parse offset-less times in UTC (contract, "Fixtures"). */
        fun parse(text: String) = WeatherBlock.parse(text, utc)

        fun fixture(name: String): String {
            val path = "shared/blocks/weather/fixtures/$name"
            return File("../../$path").takeIf { it.exists() }?.readText() ?: File("../../../$path").readText()
        }
    }

    @Test fun validFixture() {
        val b = requireNotNull(parse(fixture("valid.json")))
        assertEquals(WeatherBlock.Location("Mexico City", 19.43, -99.13), b.location)
        val c = requireNotNull(b.current)
        assertEquals(Instant.parse("2026-10-01T15:00:00Z"), c.time)
        assertEquals(WeatherCondition.PARTLY_CLOUDY, c.condition)
        assertEquals(18.2, c.tempC, 0.0)
        assertEquals(17.5, c.feelsC!!, 0.0)
        assertEquals(0.62, c.humidity!!, 0.0)
        assertEquals(9.0, c.windKmh!!, 0.0)
        assertEquals(120, c.windDeg)
        assertEquals(4, c.uv)
        assertEquals(true, c.isDay)
        assertEquals(3, b.hourly.size)
        assertEquals(WeatherCondition.RAIN, b.hourly[2].condition)
        assertEquals(0.1, b.hourly[0].precipChance!!, 0.0)
        assertEquals(listOf(LocalDate.parse("2026-10-01"), LocalDate.parse("2026-10-02")), b.daily.map { it.date })
        assertEquals(Instant.parse("2026-10-01T12:58:00Z"), b.daily[0].sunrise)
        assertEquals(WeatherCondition.MOSTLY_CLEAR, b.daily[1].condition)
        assertNull(b.daily[1].sunrise)
        assertEquals(listOf(WeatherBlock.Alert("Heavy rain warning", "moderate")), b.alerts)
    }

    @Test fun invalidFixturesRenderAsCode() {
        assertNull(parse(fixture("partial.txt")))
        assertNull(parse(fixture("malformed.json")))
        assertNull(parse(fixture("future_version.json")))
        val big = fixture("oversize.json")
        assertTrue(big.toByteArray(Charsets.UTF_8).size > WeatherBlock.MAX_BYTES)
        assertNull(parse(big))
    }

    @Test fun lenientFixtureDropsInvalidElements() {
        val b = requireNotNull(parse(fixture("lenient.json")))
        assertEquals(80, b.location?.name?.length)
        assertTrue(b.location!!.name!!.startsWith("Llanfair"))
        assertNull(b.location!!.lat)
        assertNull(b.location!!.lon)
        val c = requireNotNull(b.current)
        assertEquals(WeatherCondition.UNKNOWN, c.condition)
        assertNull(c.time); assertNull(c.humidity); assertNull(c.windDeg); assertNull(c.isDay)
        assertEquals(listOf(Instant.parse("2026-10-01T16:00:00Z"), Instant.parse("2026-10-01T18:00:00Z")), b.hourly.map { it.time })
        assertEquals(WeatherCondition.UNKNOWN, b.hourly[0].condition)
        assertNull(b.hourly[1].precipChance)
        assertEquals(listOf(LocalDate.parse("2026-10-01")), b.daily.map { it.date })
        assertEquals(listOf(WeatherBlock.Alert("Heat advisory", "unknown")), b.alerts)
    }

    @Test fun renderableRules() {
        assertNotNull(parse("""{"v":1,"daily":[{"date":"2026-10-01","high_c":20,"low_c":10}]}"""))
        assertNotNull(parse("""{"v":1,"current":{"temp_c":20}}"""))
        assertNull(parse("""{"v":1,"hourly":[{"time":"2026-10-01T10:00:00Z","temp_c":20}]}"""))
        assertNull(parse("""{"current":{"temp_c":20}}"""))
        assertNull(parse("""{"v":1,"current":{"temp_c":"20"}}"""))
    }

    @Test fun capsListLengths() {
        val hours = (0 until 30).joinToString(",") { """{"time":"2026-10-01T%02d:00:00Z","temp_c":20}""".format(it % 24) }
        val days = (0 until 12).joinToString(",") { """{"date":"2026-10-%02d","high_c":20,"low_c":10}""".format(it + 1) }
        val alerts = (0 until 7).joinToString(",") { """{"summary":"A$it","severity":"minor"}""" }
        val b = requireNotNull(parse("""{"v":1,"current":{"temp_c":1},"hourly":[$hours],"daily":[$days],"alerts":[$alerts]}"""))
        assertEquals(24, b.hourly.size)
        assertEquals(10, b.daily.size)
        assertEquals(5, b.alerts.size)
    }

    @Test fun wmoConditionTable() {
        val cases = JSONObject(fixture("conditions_wmo.json")).getJSONArray("cases")
        assertEquals(33, cases.length())
        for (i in 0 until cases.length()) {
            val c = cases.getJSONArray(i)
            assertEquals("code ${c.getInt(0)}", c.getString(1), WeatherCondition.fromWmo(c.getInt(0)).wire)
        }
    }

    @Test fun wireEnumMatchesContract() {
        assertEquals(
            listOf("clear", "mostly_clear", "partly_cloudy", "cloudy", "fog", "drizzle", "rain",
                "heavy_rain", "sleet", "snow", "hail", "thunderstorm", "windy", "unknown"),
            WeatherCondition.entries.map { it.wire },
        )
    }

    @Test fun refreshPrompt() {
        assertEquals("Refresh the weather for Mexico City.", parse(fixture("valid.json"))!!.refreshPrompt)
        assertEquals("Refresh the weather for my location.", parse("""{"v":1,"current":{"temp_c":20}}""")!!.refreshPrompt)
    }

    @Test fun roundTripThroughFencedMarkdown() {
        val b = requireNotNull(parse(fixture("valid.json")))
        val md = b.fencedMarkdown(ZoneId.of("America/Mexico_City"))
        assertTrue(md.startsWith("```weather\n") && md.endsWith("\n```"))
        val body = md.removePrefix("```weather\n").removeSuffix("\n```")
        assertTrue(body, body.contains("\"time\":\"2026-10-01T09:00:00-06:00\""))
        assertEquals(b, WeatherBlock.parse(body, ZoneId.of("America/Mexico_City")))
    }

    @Test fun atLimitFixtureIsAccepted() {
        val raw = fixture("at_limit.json")
        assertEquals(16384, raw.toByteArray(Charsets.UTF_8).size)
        assertEquals(parse(fixture("valid.json")), parse(raw))
    }

    @Test fun rangesInKeepsEveryBoundary() {
        val b = requireNotNull(parse(fixture("ranges_in.json")))
        assertEquals(WeatherBlock.Location(null, -90.0, 180.0), b.location)
        val c = requireNotNull(b.current)
        assertEquals(Instant.parse("2026-09-30T15:00:00Z"), c.time)
        assertEquals(WeatherCondition.UNKNOWN, c.condition)
        assertEquals(-100.0, c.tempC, 0.0); assertEquals(100.0, c.feelsC!!, 0.0)
        assertEquals(1.0, c.humidity!!, 0.0); assertEquals(500.0, c.windKmh!!, 0.0)
        assertEquals(0, c.windDeg); assertEquals(20, c.uv); assertEquals(false, c.isDay)
        assertEquals(2, b.hourly.size)
        assertEquals(100.0, b.hourly[0].tempC, 0.0); assertEquals(0.0, b.hourly[0].precipChance!!, 0.0)
        assertEquals(WeatherCondition.UNKNOWN, b.hourly[0].condition)
        assertEquals(Instant.parse("2026-10-01T11:00:00Z"), b.hourly[1].time)
        assertEquals(listOf(LocalDate.parse("1000-01-01"), LocalDate.parse("9999-12-31")), b.daily.map { it.date })
        assertEquals(WeatherCondition.UNKNOWN, b.daily[0].condition)
        assertEquals(Instant.parse("2026-10-02T00:58:00.500Z"), b.daily[0].sunrise)
        assertEquals(Instant.parse("2026-10-01T18:55:00Z"), b.daily[0].sunset)
        assertEquals(listOf("A" to "extreme", "B" to "unknown", "C" to "unknown"), b.alerts.map { it.summary to it.severity })
    }

    @Test fun rangesOutDropsFieldsNeverClamps() {
        val b = requireNotNull(parse(fixture("ranges_out.json")))
        assertNull(b.location)
        val c = requireNotNull(b.current)
        assertEquals(WeatherCondition.CLEAR, c.condition)
        assertEquals(18.0, c.tempC, 0.0)
        assertNull(c.time); assertNull(c.feelsC); assertNull(c.humidity); assertNull(c.windKmh)
        assertNull(c.windDeg); assertNull(c.uv); assertNull(c.isDay)
        assertEquals(listOf(Instant.parse("2026-10-01T11:00:00Z")), b.hourly.map { it.time })
        assertNull(b.hourly[0].precipChance)
        assertEquals(WeatherCondition.UNKNOWN, b.hourly[0].condition)
        assertEquals(listOf(LocalDate.parse("2026-02-28")), b.daily.map { it.date })
        assertNull(b.daily[0].precipChance); assertNull(b.daily[0].sunrise)
        assertTrue(b.alerts.isEmpty())
    }

    @Test fun capsApplyAfterValidation() {
        val b = requireNotNull(parse(fixture("limits.json")))
        assertEquals((1..4).map { it.toDouble() } + (6..25).map { it.toDouble() }, b.hourly.map { it.tempC })
        assertEquals(10, b.daily.size)
        assertEquals(11.0, b.daily.last().lowC, 0.0)
        assertEquals(listOf(1.0, 2.0) + (4..11).map { it.toDouble() }, b.daily.map { it.lowC })
        assertEquals((1..5).map { "Alert $it" }, b.alerts.map { it.summary })
        assertEquals(listOf("moderate", "severe", "extreme", "unknown", "minor"), b.alerts.map { it.severity })
    }

    @Test fun textRulesTrimThenCutByCodePoints() {
        val b = requireNotNull(parse(fixture("text.json")))
        assertEquals("a".repeat(79) + " ", b.location!!.name)
        assertEquals(3, b.alerts.size)
        val first = b.alerts[0].summary
        assertEquals(200, first.codePointCount(0, first.length))
        assertEquals("a".repeat(199) + "\uD83D\uDE00", first)
        assertEquals("b".repeat(199) + " ", b.alerts[1].summary)
        assertEquals("severe", b.alerts[1].severity)
        assertEquals(WeatherBlock.Alert("Short", "extreme"), b.alerts[2])
    }

    @Test fun dateTimeGrammarTable() {
        val cases = JSONObject(fixture("time_cases.json"))
        val dt = cases.getJSONArray("datetime")
        for (i in 0 until dt.length()) {
            val c = dt.getJSONArray(i)
            val input = c.getString(0)
            val expected = if (c.isNull(1)) null else Instant.ofEpochMilli(c.getLong(1))
            val body = JSONObject().put("v", 1).put("current", JSONObject().put("temp_c", 1).put("time", input)).toString()
            assertEquals(input, expected, parse(body)!!.current!!.time)
        }
        val days = cases.getJSONArray("date")
        for (i in 0 until days.length()) {
            val c = days.getJSONArray(i)
            val body = JSONObject().put("v", 1)
                .put("daily", JSONArray().put(JSONObject().put("date", c.getString(0)).put("high_c", 1).put("low_c", 0))).toString()
            assertEquals(c.getString(0), c.getBoolean(1), parse(body) != null)
        }
    }

    @Test fun topLevelStrictnessTable() {
        val cases = JSONObject(fixture("top_level.json")).getJSONArray("cases")
        for (i in 0 until cases.length()) {
            val c = cases.getJSONArray(i)
            assertEquals(c.getString(0), c.getBoolean(1), parse(c.getString(0)) != null)
        }
    }
}
