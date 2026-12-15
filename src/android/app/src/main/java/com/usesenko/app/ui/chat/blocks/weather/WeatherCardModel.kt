package com.usesenko.app.ui.chat.blocks.weather

import com.usesenko.app.ui.chat.blocks.chart.ChartKind
import com.usesenko.app.ui.chat.blocks.chart.ChartPoint
import com.usesenko.app.ui.chat.blocks.chart.ChartSeries
import com.usesenko.app.ui.chat.blocks.chart.ChartSpec
import com.usesenko.app.ui.chat.blocks.chart.ChartX
import com.usesenko.app.ui.chat.blocks.chart.ChartXType
import com.usesenko.app.weather.WeatherBlock
import java.text.NumberFormat
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.TextStyle
import java.util.Locale

enum class TempUnit { CELSIUS, FAHRENHEIT }
enum class SpeedUnit { KMH, MPH }
data class WeatherUnits(val temp: TempUnit, val speed: SpeedUnit) {
    companion object {
        private val FAHRENHEIT_REGIONS = setOf("US", "LR", "MM", "BS", "BZ", "KY", "PW")
        private val MPH_REGIONS = setOf("US", "LR", "MM", "GB")

        /**
         * Honors the Unicode extensions Android 14+ writes for unit preferences ("mu" temperature,
         * "ms" measurement system), then falls back to the region.
         */
        fun forLocale(locale: Locale): WeatherUnits {
            val region = locale.country.uppercase(Locale.ROOT)
            val system = locale.getUnicodeLocaleType("ms")
            val temp = when {
                locale.getUnicodeLocaleType("mu") == "fahrenhe" -> TempUnit.FAHRENHEIT
                locale.getUnicodeLocaleType("mu") == "celsius" -> TempUnit.CELSIUS
                system == "ussystem" -> TempUnit.FAHRENHEIT
                system == "metric" || system == "uksystem" -> TempUnit.CELSIUS
                region in FAHRENHEIT_REGIONS -> TempUnit.FAHRENHEIT
                else -> TempUnit.CELSIUS
            }
            val speed = when {
                system == "ussystem" || system == "uksystem" -> SpeedUnit.MPH
                system == "metric" -> SpeedUnit.KMH
                region in MPH_REGIONS -> SpeedUnit.MPH
                else -> SpeedUnit.KMH
            }
            return WeatherUnits(temp, speed)
        }
    }
}

/** Rounds halves away from zero (iOS parity). */
private fun roundHalfAway(v: Double): Long = (Math.signum(v) * Math.round(Math.abs(v))).toLong()

/** Locale-aware display; blocks are metric (contract: src/shared/blocks/weather/README.md). */
object WeatherFormat {
    fun tempValue(c: Double, unit: TempUnit): Double = if (unit == TempUnit.FAHRENHEIT) c * 9.0 / 5.0 + 32.0 else c

    fun temp(c: Double, unit: TempUnit, locale: Locale): String =
        NumberFormat.getIntegerInstance(locale).format(roundHalfAway(tempValue(c, unit))) + "°"

    fun wind(kmh: Double, unit: SpeedUnit, locale: Locale): String {
        val v = if (unit == SpeedUnit.MPH) kmh / 1.609344 else kmh
        return NumberFormat.getIntegerInstance(locale).format(roundHalfAway(v)) + if (unit == SpeedUnit.MPH) " mph" else " km/h"
    }

    fun percent(fraction: Double, locale: Locale): String = NumberFormat.getPercentInstance(locale).format(fraction)

    /** 8-point compass for the direction the wind comes from. */
    fun compass(degrees: Int): String =
        listOf("N", "NE", "E", "SE", "S", "SW", "W", "NW")[(degrees.mod(360) + 22) / 45 % 8]

    fun hour(t: Instant, zone: ZoneId, locale: Locale, is24h: Boolean): String =
        DateTimeFormatter.ofPattern(if (is24h) "HH" else "h a", locale).withZone(zone).format(t)

    fun clock(t: Instant, zone: ZoneId, locale: Locale, is24h: Boolean): String =
        DateTimeFormatter.ofPattern(if (is24h) "HH:mm" else "h:mm a", locale).withZone(zone).format(t)

    fun day(date: LocalDate, today: LocalDate, locale: Locale, todayLabel: String): String =
        if (date == today) todayLabel else date.dayOfWeek.getDisplayName(TextStyle.SHORT, locale)
}

/** Fixed card geometry and derived values. */
object WeatherCardLayout {
    /** Fixed per block: never re-measured after layout. */
    fun bodyHeightDp(block: WeatherBlock): Int = if (block.hourly.isEmpty()) 96 else 168

    /** Inline strip: every third hour, at most 8 cells (24 h). The card's tap overlay rules out scrolling. */
    fun inlineHours(block: WeatherBlock): List<WeatherBlock.Hour> = block.hourly.filterIndexed { i, _ -> i % 3 == 0 }.take(8)

    /** Daytime when [t] is between a day's sunrise and sunset; true when no sun times are known. */
    fun isDay(t: Instant, block: WeatherBlock): Boolean {
        val windows = block.daily.mapNotNull { d -> if (d.sunrise != null && d.sunset != null) d.sunrise to d.sunset else null }
        if (windows.isEmpty()) return true
        return windows.any { (rise, set) -> !t.isBefore(rise) && t.isBefore(set) }
    }

    fun span(days: List<WeatherBlock.Day>): ClosedFloatingPointRange<Double>? {
        val lo = days.minOfOrNull { it.lowC } ?: return null
        val hi = days.maxOfOrNull { it.highC } ?: return null
        return if (lo <= hi) lo..hi else null
    }

    /** Start/end of a day's low–high bar as fractions of [span] (full width when flat). */
    fun rangeFractions(low: Double, high: Double, span: ClosedFloatingPointRange<Double>): Pair<Float, Float> {
        val width = span.endInclusive - span.start
        if (width <= 0) return 0f to 1f
        val s = ((low - span.start) / width).coerceIn(0.0, 1.0)
        val e = ((high - span.start) / width).coerceIn(0.0, 1.0)
        return s.toFloat() to maxOf(s, e).toFloat()
    }
}

/** Chart specs for the full-screen view (rendered by RichChart, Section B). Titles come from string resources. */
object WeatherCharts {
    fun temperature(block: WeatherBlock, unit: TempUnit, title: String): ChartSpec? {
        if (block.hourly.size < 2) return null
        val points = block.hourly.map { ChartPoint(ChartX.Time(it.time.toEpochMilli()), WeatherFormat.tempValue(it.tempC, unit)) }
        return ChartSpec(title, ChartKind.LINE, ChartXType.TIME, null, null,
            if (unit == TempUnit.FAHRENHEIT) "°F" else "°C", listOf(ChartSeries(title, points)))
    }

    fun precipitation(block: WeatherBlock, title: String): ChartSpec? {
        val points = block.hourly.mapNotNull { h ->
            h.precipChance?.let { ChartPoint(ChartX.Time(h.time.toEpochMilli()), Math.round(it * 100).toDouble()) }
        }
        if (points.size < 2) return null
        return ChartSpec(title, ChartKind.BAR, ChartXType.TIME, null, null, "%", listOf(ChartSeries(title, points)))
    }
}
