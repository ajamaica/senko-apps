package com.usesenko.app.weather

import com.usesenko.app.ui.chat.blocks.parseLenientDate
import com.usesenko.app.ui.chat.blocks.parseLenientTime
import org.json.JSONArray
import org.json.JSONObject
import java.time.Instant
import java.time.ZoneId
import java.time.ZoneOffset

/**
 * Open-Meteo forecast JSON ([com.usesenko.app.offload.WeatherManager.fetchWeatherJson], `timezone=auto`)
 * → shared weather block. Contract: src/shared/blocks/weather/README.md.
 * Open-Meteo times are local to the location without an offset; the `timezone` zone (else `utc_offset_seconds`) anchors them.
 * Only values [WeatherBlock.parse] accepts are emitted: out-of-range values are dropped or clamped here.
 */
object OpenMeteoWeatherBlock {
    private const val MAX_OFFSET_SECONDS = 18 * 3600

    fun build(json: JSONObject, lat: Double, lon: Double, name: String?): WeatherBlock? {
        // Prefer the named zone so wall times after a DST change inside the window resolve correctly
        // (LocalDateTime.atZone: gap forward, overlap first occurrence); fall back to the fixed offset.
        val zone: ZoneId = runCatching { ZoneId.of(json.optString("timezone")) }.getOrNull()
            ?: ZoneOffset.ofTotalSeconds(
                (json.opt("utc_offset_seconds") as? Number)?.toInt()?.takeIf { it in -MAX_OFFSET_SECONDS..MAX_OFFSET_SECONDS } ?: 0)
        fun instant(v: Any?): Instant? =
            (v as? String)?.let { parseLenientTime(it, zone, allowDateOnly = false) }?.let(Instant::ofEpochMilli)
        fun num(a: JSONArray?, i: Int): Double? = WeatherBlock.num(a?.opt(i))
        fun num(o: JSONObject?, k: String): Double? = WeatherBlock.num(o?.opt(k))
        fun cond(code: Double?): WeatherCondition = code?.let { WeatherCondition.fromWmo(it.toInt()) } ?: WeatherCondition.UNKNOWN
        fun fraction(v: Double?): Double? = v?.let { round2(it.coerceIn(0.0, 1.0)) }
        fun chance(pct: Double?): Double? = fraction(pct?.div(100.0))
        /** Rounded temperature, null when outside the contract range. */
        fun temp(v: Double?): Double? = v?.let(::round1)?.takeIf { it in -100.0..100.0 }

        val c = json.optJSONObject("current")
        val current = temp(num(c, "temperature_2m"))?.let { t ->
            WeatherBlock.Current(
                time = instant(c?.opt("time")),
                condition = cond(num(c, "weather_code")),
                tempC = t,
                feelsC = temp(num(c, "apparent_temperature")),
                humidity = fraction(num(c, "relative_humidity_2m")?.div(100.0)),
                windKmh = num(c, "wind_speed_10m")?.let { round1(it.coerceIn(0.0, 500.0)) },
                windDeg = num(c, "wind_direction_10m")?.let { Math.round(it.coerceIn(0.0, 360.0)).toInt() % 360 },
                uv = num(c, "uv_index")?.let { Math.round(it.coerceIn(0.0, 20.0)).toInt() },
                isDay = num(c, "is_day")?.let { it >= 1.0 },
            )
        }

        val cutoff = current?.time?.minusSeconds(3600)
        val h = json.optJSONObject("hourly")
        val ht = h?.optJSONArray("time")
        val hourly = (0 until (ht?.length() ?: 0)).mapNotNull { i ->
            val time = instant(ht?.opt(i)) ?: return@mapNotNull null
            if (cutoff != null && !time.isAfter(cutoff)) return@mapNotNull null
            val t = temp(num(h?.optJSONArray("temperature_2m"), i)) ?: return@mapNotNull null
            WeatherBlock.Hour(time, t, chance(num(h?.optJSONArray("precipitation_probability"), i)),
                cond(num(h?.optJSONArray("weather_code"), i)))
        }.take(WeatherBlock.MAX_HOURLY)

        val d = json.optJSONObject("daily")
        val dt = d?.optJSONArray("time")
        val daily = (0 until (dt?.length() ?: 0)).mapNotNull { i ->
            val date = (dt?.opt(i) as? String)?.let(::parseLenientDate) ?: return@mapNotNull null
            val hi = temp(num(d?.optJSONArray("temperature_2m_max"), i)) ?: return@mapNotNull null
            val lo = temp(num(d?.optJSONArray("temperature_2m_min"), i)) ?: return@mapNotNull null
            WeatherBlock.Day(date, maxOf(hi, lo), minOf(hi, lo),
                chance(num(d?.optJSONArray("precipitation_probability_max"), i)),
                cond(num(d?.optJSONArray("weather_code"), i)),
                instant(d?.optJSONArray("sunrise")?.opt(i)), instant(d?.optJSONArray("sunset")?.opt(i)))
        }.take(WeatherBlock.MAX_DAILY)

        if (current == null && daily.isEmpty()) return null
        val coordinates = lat in -90.0..90.0 && lon in -180.0..180.0
        val cleanName = WeatherBlock.cleanName(name)
        val location = if (cleanName != null || coordinates)
            WeatherBlock.Location(cleanName, if (coordinates) round2(lat) else null, if (coordinates) round2(lon) else null)
        else null
        return WeatherBlock(location, current, hourly, daily, alerts = emptyList())
    }
}
