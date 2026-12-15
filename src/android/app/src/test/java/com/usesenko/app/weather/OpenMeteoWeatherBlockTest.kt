package com.usesenko.app.weather

import com.usesenko.app.offload.WeatherManager
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

class OpenMeteoWeatherBlockTest {
    private val sample = JSONObject("""
        {"latitude":19.4375,"longitude":-99.125,"utc_offset_seconds":-21600,"timezone":"America/Mexico_City",
         "current":{"time":"2026-10-01T09:15","temperature_2m":18.24,"relative_humidity_2m":62,"apparent_temperature":17.46,
           "precipitation":0.0,"weather_code":2,"wind_speed_10m":9.04,"wind_direction_10m":119.6,"is_day":1,"uv_index":4.35},
         "hourly":{"time":["2026-10-01T08:00","2026-10-01T09:00","2026-10-01T10:00","2026-10-01T11:00"],
           "temperature_2m":[17.0,18.0,19.04,null],"precipitation_probability":[0,10,20,30],"weather_code":[1,2,61,95],
           "wind_speed_10m":[5,6,7,8]},
         "daily":{"time":["2026-10-01","2026-10-02","bad"],"weather_code":[63,1,0],
           "temperature_2m_max":[23.0,24.46,20],"temperature_2m_min":[12.0,12.8,10],"precipitation_sum":[3.1,0,0],
           "precipitation_probability_max":[40,10,0],"sunrise":["2026-10-01T06:58","2026-10-02T06:58","x"],
           "sunset":["2026-10-01T18:55","2026-10-02T18:54","x"]}}
    """.trimIndent())

    @Test fun normalizesCurrent() {
        val b = requireNotNull(OpenMeteoWeatherBlock.build(sample, 19.4326, -99.1332, "Mexico City"))
        assertEquals(WeatherBlock.Location("Mexico City", 19.43, -99.13), b.location)
        val c = requireNotNull(b.current)
        assertEquals(Instant.parse("2026-10-01T15:15:00Z"), c.time)
        assertEquals(WeatherCondition.PARTLY_CLOUDY, c.condition)
        assertEquals(18.2, c.tempC, 0.0)
        assertEquals(17.5, c.feelsC!!, 0.0)
        assertEquals(0.62, c.humidity!!, 0.0)
        assertEquals(9.0, c.windKmh!!, 0.0)
        assertEquals(120, c.windDeg)
        assertEquals(4, c.uv)
        assertEquals(true, c.isDay)
        assertTrue(b.alerts.isEmpty())
    }

    @Test fun hourlyStartsAtCurrentHourAndSkipsNulls() {
        val b = requireNotNull(OpenMeteoWeatherBlock.build(sample, 19.43, -99.13, null))
        assertEquals(listOf(Instant.parse("2026-10-01T15:00:00Z"), Instant.parse("2026-10-01T16:00:00Z")), b.hourly.map { it.time })
        assertEquals(18.0, b.hourly[0].tempC, 0.0)
        assertEquals(0.1, b.hourly[0].precipChance!!, 0.0)
        assertEquals(19.0, b.hourly[1].tempC, 0.0)
        assertEquals(WeatherCondition.RAIN, b.hourly[1].condition)
    }

    @Test fun dailyDropsInvalidDates() {
        val b = requireNotNull(OpenMeteoWeatherBlock.build(sample, 19.43, -99.13, null))
        assertEquals(listOf(LocalDate.parse("2026-10-01"), LocalDate.parse("2026-10-02")), b.daily.map { it.date })
        assertEquals(WeatherCondition.RAIN, b.daily[0].condition)
        assertEquals(0.4, b.daily[0].precipChance!!, 0.0)
        assertEquals(Instant.parse("2026-10-01T12:58:00Z"), b.daily[0].sunrise)
        assertEquals(24.5, b.daily[1].highC, 0.0)
        assertNull(b.location?.name)
    }

    @Test fun outputUsesDeviceZoneAndRoundTrips() {
        val b = requireNotNull(OpenMeteoWeatherBlock.build(sample, 19.43, -99.13, "Mexico City"))
        val mx = b.fencedMarkdown(ZoneId.of("America/Mexico_City")).removePrefix("```weather\n").removeSuffix("\n```")
        assertTrue(mx, mx.contains("\"time\":\"2026-10-01T09:15:00-06:00\""))
        val utc = b.fencedMarkdown(ZoneId.of("UTC")).removePrefix("```weather\n").removeSuffix("\n```")
        assertTrue(utc, utc.contains("\"time\":\"2026-10-01T15:15:00Z\""))
        assertEquals(b, WeatherBlock.parse(mx))
    }

    @Test fun nothingRenderableIsNull() {
        assertNull(OpenMeteoWeatherBlock.build(JSONObject("""{"utc_offset_seconds":0}"""), 0.0, 0.0, null))
    }

    @Test fun forecastUrlRequestsCardFields() {
        val url = WeatherManager.forecastUrl(19.43, -99.13)
        assertTrue(url, url.contains("latitude=19.43&longitude=-99.13"))
        assertTrue(url, url.contains("is_day,uv_index"))
        assertTrue(url, url.contains("&timezone=auto"))
    }

    @Test fun outOfRangeValuesAreDroppedOrClampedSoTheParserAcceptsTheBlock() {
        val j = JSONObject("""
            {"utc_offset_seconds":0,
             "current":{"time":"2026-10-01T09:00","temperature_2m":18,"apparent_temperature":150,"relative_humidity_2m":130,
               "wind_speed_10m":600,"wind_direction_10m":361,"uv_index":25,"weather_code":2,"is_day":0},
             "hourly":{"time":["2026-10-01T09:00","2026-10-01T10:00"],"temperature_2m":[120,5],"precipitation_probability":[0,150],"weather_code":[0,0]},
             "daily":{"time":["2026-10-01","2026-10-02"],"temperature_2m_max":[10,200],"temperature_2m_min":[20,0],
               "weather_code":[0,0],"precipitation_probability_max":[0,0]}}
        """.trimIndent())
        val b = requireNotNull(OpenMeteoWeatherBlock.build(j, 95.0, 0.0, null))
        assertNull(b.location)
        val c = requireNotNull(b.current)
        assertNull(c.feelsC)
        assertEquals(1.0, c.humidity!!, 0.0); assertEquals(500.0, c.windKmh!!, 0.0)
        assertEquals(0, c.windDeg); assertEquals(20, c.uv); assertEquals(false, c.isDay)
        assertEquals(listOf(5.0), b.hourly.map { it.tempC })
        assertEquals(1.0, b.hourly[0].precipChance!!, 0.0)
        assertEquals(1, b.daily.size)
        assertEquals(20.0, b.daily[0].highC, 0.0); assertEquals(10.0, b.daily[0].lowC, 0.0)
        assertEquals(b, WeatherBlock.parse(b.fencedMarkdown(ZoneId.of("UTC")).removePrefix("```weather\n").removeSuffix("\n```"), ZoneId.of("UTC")))
    }

    @Test fun dstChangeInsideTheWindowUsesTheNamedZone() {
        // New York falls back on 2026-11-01: 10-31 is EDT (-04:00), 11-02 is EST (-05:00); the response offset is the current one.
        val j = JSONObject("""
            {"utc_offset_seconds":-14400,"timezone":"America/New_York",
             "daily":{"time":["2026-10-31","2026-11-02"],"temperature_2m_max":[15,12],"temperature_2m_min":[5,3],
               "sunrise":["2026-10-31T07:30","2026-11-02T06:35"],"sunset":["2026-10-31T17:50","2026-11-02T16:48"]}}
        """.trimIndent())
        val b = requireNotNull(OpenMeteoWeatherBlock.build(j, 40.71, -74.0, null))
        assertEquals(Instant.parse("2026-10-31T11:30:00Z"), b.daily[0].sunrise)
        assertEquals(Instant.parse("2026-10-31T21:50:00Z"), b.daily[0].sunset)
        assertEquals(Instant.parse("2026-11-02T11:35:00Z"), b.daily[1].sunrise)
        assertEquals(Instant.parse("2026-11-02T21:48:00Z"), b.daily[1].sunset)
    }

    @Test fun invalidZoneFallsBackToTheFixedOffset() {
        val j = JSONObject("""{"utc_offset_seconds":-21600,"timezone":"Nope/Zone","current":{"time":"2026-10-01T09:15","temperature_2m":18}}""")
        assertEquals(Instant.parse("2026-10-01T15:15:00Z"), OpenMeteoWeatherBlock.build(j, 0.0, 0.0, null)!!.current!!.time)
    }

    @Test fun roundingHalvesGoAwayFromZero() {
        val j = JSONObject("""{"current":{"temperature_2m":-2.25}}""")
        assertEquals(-2.3, OpenMeteoWeatherBlock.build(j, 0.0, 0.0, null)!!.current!!.tempC, 0.0)
        assertEquals(2.3, round1(2.25), 0.0)
    }
}
