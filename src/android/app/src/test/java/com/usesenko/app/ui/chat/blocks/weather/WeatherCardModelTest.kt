package com.usesenko.app.ui.chat.blocks.weather

import com.usesenko.app.ui.chat.blocks.RichBlockRegistry
import com.usesenko.app.ui.chat.blocks.chart.ChartKind
import com.usesenko.app.ui.chat.blocks.chart.ChartX
import com.usesenko.app.ui.chat.blocks.chart.ChartXType
import com.usesenko.app.weather.WeatherBlock
import com.usesenko.app.weather.WeatherBlockTest
import com.usesenko.app.weather.WeatherCondition
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.util.Locale

class WeatherCardModelTest {
    private val valid = requireNotNull(WeatherBlock.parse(WeatherBlockTest.fixture("valid.json")))
    private val mx = ZoneId.of("America/Mexico_City")

    @Test fun registeredCaseInsensitively() {
        assertSame(WeatherBlockRenderer, RichBlockRegistry.renderer("Weather"))
        assertEquals(WeatherBlock.MAX_BYTES, WeatherBlockRenderer.maxBytes)
    }

    @Test fun fixedBodyHeight() {
        assertEquals(168, WeatherCardLayout.bodyHeightDp(valid))
        assertEquals(96, WeatherCardLayout.bodyHeightDp(valid.copy(hourly = emptyList())))
    }

    @Test fun inlineHoursSampleEveryThirdHour() {
        val hours = (0 until 24).map { WeatherBlock.Hour(Instant.ofEpochSecond(it * 3600L), it.toDouble(), null, WeatherCondition.CLEAR) }
        assertEquals(listOf(0.0, 3.0, 6.0, 9.0, 12.0, 15.0, 18.0, 21.0), WeatherCardLayout.inlineHours(valid.copy(hourly = hours)).map { it.tempC })
        assertEquals(1, WeatherCardLayout.inlineHours(valid.copy(hourly = hours.take(2))).size)
    }

    @Test fun isDayUsesSunriseAndSunset() {
        assertTrue(WeatherCardLayout.isDay(Instant.parse("2026-10-01T16:00:00Z"), valid))
        assertFalse(WeatherCardLayout.isDay(Instant.parse("2026-10-02T02:00:00Z"), valid))
        val noSun = valid.copy(daily = valid.daily.map { it.copy(sunrise = null, sunset = null) })
        assertTrue(WeatherCardLayout.isDay(Instant.parse("2026-10-02T02:00:00Z"), noSun))
    }

    @Test fun rangeBars() {
        val span = requireNotNull(WeatherCardLayout.span(valid.daily))
        assertEquals(12.0, span.start, 0.0)
        assertEquals(24.5, span.endInclusive, 0.0)
        val (s, e) = WeatherCardLayout.rangeFractions(12.0, 23.0, span)
        assertEquals(0f, s, 0.0001f)
        assertEquals(0.88f, e, 0.0001f)
        assertEquals(0f to 1f, WeatherCardLayout.rangeFractions(5.0, 5.0, 5.0..5.0))
        assertNull(WeatherCardLayout.span(emptyList()))
    }

    @Test fun units() {
        assertEquals("18°", WeatherFormat.temp(18.2, TempUnit.CELSIUS, Locale.US))
        assertEquals("65°", WeatherFormat.temp(18.2, TempUnit.FAHRENHEIT, Locale.US))
        assertEquals("-3°", WeatherFormat.temp(-2.6, TempUnit.CELSIUS, Locale.US))
        assertEquals(66.2, WeatherFormat.tempValue(19.0, TempUnit.FAHRENHEIT), 0.001)
        assertEquals("10 mph", WeatherFormat.wind(16.09, SpeedUnit.MPH, Locale.US))
        assertEquals("9 km/h", WeatherFormat.wind(9.0, SpeedUnit.KMH, Locale.US))
        assertEquals("40%", WeatherFormat.percent(0.4, Locale.US))
    }

    @Test fun unitsFollowLocaleExtensionsThenRegion() {
        fun u(tag: String) = WeatherUnits.forLocale(Locale.forLanguageTag(tag))
        val f = TempUnit.FAHRENHEIT; val c = TempUnit.CELSIUS
        assertEquals(WeatherUnits(f, SpeedUnit.KMH), u("de-DE-u-mu-fahrenhe"))
        assertEquals(WeatherUnits(c, SpeedUnit.MPH), u("en-GB"))
        assertEquals(WeatherUnits(f, SpeedUnit.MPH), u("en-GB-u-ms-ussystem"))
        assertEquals(WeatherUnits(f, SpeedUnit.MPH), u("en-US"))
        assertEquals(WeatherUnits(c, SpeedUnit.KMH), u("fr-FR"))
        assertEquals(WeatherUnits(c, SpeedUnit.KMH), u("en"))
        assertEquals(WeatherUnits(c, SpeedUnit.KMH), u("en-US-u-ms-metric"))
        assertEquals(WeatherUnits(c, SpeedUnit.MPH), u("en-US-u-mu-celsius-ms-ussystem").copy(temp = c))
    }

    @Test fun roundsHalvesAwayFromZero() {
        assertEquals("-3°", WeatherFormat.temp(-2.5, TempUnit.CELSIUS, Locale.US))
        assertEquals("3°", WeatherFormat.temp(2.5, TempUnit.CELSIUS, Locale.US))
    }

    @Test fun refreshPromptNamesTheLocation() {
        assertEquals("Refresh the weather for Mexico City.", valid.copy(location = WeatherBlock.Location("Mexico City", null, null)).refreshPrompt)
        assertEquals("Refresh the weather for my location.", valid.copy(location = null).refreshPrompt)
    }

    @Test fun compassHourAndDay() {
        assertEquals("SE", WeatherFormat.compass(120))
        assertEquals("N", WeatherFormat.compass(350))
        assertEquals("NE", WeatherFormat.compass(23))
        val t = Instant.parse("2026-10-01T16:00:00Z")
        assertEquals("10 AM", WeatherFormat.hour(t, mx, Locale.US, is24h = false))
        assertEquals("10", WeatherFormat.hour(t, mx, Locale.US, is24h = true))
        assertEquals("10:00", WeatherFormat.clock(t, mx, Locale.US, is24h = true))
        val today = LocalDate.parse("2026-10-01")
        assertEquals("Today", WeatherFormat.day(today, today, Locale.US, "Today"))
        assertEquals("Fri", WeatherFormat.day(LocalDate.parse("2026-10-02"), today, Locale.US, "Today"))
    }

    @Test fun chartSpecs() {
        val t = requireNotNull(WeatherCharts.temperature(valid, TempUnit.FAHRENHEIT, "Temperature"))
        assertEquals(ChartKind.LINE, t.kind)
        assertEquals(ChartXType.TIME, t.xType)
        assertEquals("°F", t.yUnit)
        assertEquals(3, t.series.single().points.size)
        assertEquals(ChartX.Time(Instant.parse("2026-10-01T16:00:00Z").toEpochMilli()), t.series[0].points[0].x)
        assertEquals(66.2, t.series[0].points[0].y, 0.001)
        val p = requireNotNull(WeatherCharts.precipitation(valid, "Chance of precipitation"))
        assertEquals(ChartKind.BAR, p.kind)
        assertEquals("%", p.yUnit)
        assertEquals(listOf(10.0, 20.0, 40.0), p.series[0].points.map { it.y })
        val one = valid.copy(hourly = valid.hourly.take(1))
        assertNull(WeatherCharts.temperature(one, TempUnit.CELSIUS, "T"))
        assertNull(WeatherCharts.precipitation(one, "P"))
    }
}
