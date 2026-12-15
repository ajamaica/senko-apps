package com.usesenko.app.weather

import com.usesenko.app.ui.chat.blocks.lenientList
import com.usesenko.app.ui.chat.blocks.parseLenientDate
import com.usesenko.app.ui.chat.blocks.parseLenientTime
import com.usesenko.app.ui.chat.blocks.trimmedTruncated
import org.json.JSONArray
import org.json.JSONObject
import org.json.JSONTokener
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

/** Shared weather condition. Contract: src/shared/blocks/weather/README.md. */
enum class WeatherCondition(val wire: String) {
    CLEAR("clear"), MOSTLY_CLEAR("mostly_clear"), PARTLY_CLOUDY("partly_cloudy"), CLOUDY("cloudy"),
    FOG("fog"), DRIZZLE("drizzle"), RAIN("rain"), HEAVY_RAIN("heavy_rain"), SLEET("sleet"),
    SNOW("snow"), HAIL("hail"), THUNDERSTORM("thunderstorm"), WINDY("windy"), UNKNOWN("unknown");

    companion object {
        /** Exact, case-sensitive match; anything else (including non-strings) is [UNKNOWN]. */
        fun fromWire(v: Any?): WeatherCondition = entries.firstOrNull { it.wire == v } ?: UNKNOWN

        /** WMO weather interpretation code (Open-Meteo `weather_code`). */
        fun fromWmo(code: Int): WeatherCondition = when (code) {
            0 -> CLEAR
            1 -> MOSTLY_CLEAR
            2 -> PARTLY_CLOUDY
            3 -> CLOUDY
            45, 48 -> FOG
            in 51..57 -> DRIZZLE
            61, 63, 80, 81 -> RAIN
            65, 82 -> HEAVY_RAIN
            66, 67 -> SLEET
            in 71..77, 85, 86 -> SNOW
            95 -> THUNDERSTORM
            96, 99 -> HAIL
            else -> UNKNOWN
        }
    }
}

/** Rounds halves away from zero (like iOS `.rounded()`), unlike Math.round which goes toward +infinity. */
private fun roundTo(v: Double, k: Double): Double = Math.signum(v) * Math.round(Math.abs(v) * k) / k
internal fun round1(v: Double): Double = roundTo(v, 10.0)
internal fun round2(v: Double): Double = roundTo(v, 100.0)

/** Parsed ```weather block (v1). Contract and limits: src/shared/blocks/weather/README.md. */
data class WeatherBlock(
    val location: Location?,
    val current: Current?,
    val hourly: List<Hour>,
    val daily: List<Day>,
    val alerts: List<Alert>,
) {
    data class Location(val name: String?, val lat: Double?, val lon: Double?)
    data class Current(
        val time: Instant?, val condition: WeatherCondition, val tempC: Double, val feelsC: Double?,
        val humidity: Double?, val windKmh: Double?, val windDeg: Int?, val uv: Int?, val isDay: Boolean?,
    )
    data class Hour(val time: Instant, val tempC: Double, val precipChance: Double?, val condition: WeatherCondition)
    data class Day(
        val date: LocalDate, val highC: Double, val lowC: Double, val precipChance: Double?,
        val condition: WeatherCondition, val sunrise: Instant?, val sunset: Instant?,
    )
    data class Alert(val summary: String, val severity: String)

    /** What "↻ Refresh" sends (contract wording; a prompt for the model, not localized). */
    val refreshPrompt: String get() = "Refresh the weather for ${location?.name ?: "my location"}."

    fun toJson(zone: ZoneId = ZoneId.systemDefault()): JSONObject {
        fun t(i: Instant) = ISO_OUT.format(i.atZone(zone))
        val o = JSONObject().put("v", 1)
        location?.let { l ->
            val j = JSONObject()
            l.name?.let { j.put("name", it) }
            if (l.lat != null && l.lon != null) j.put("lat", l.lat).put("lon", l.lon)
            o.put("location", j)
        }
        current?.let { c ->
            val j = JSONObject().put("condition", c.condition.wire).put("temp_c", c.tempC)
            c.time?.let { j.put("time", t(it)) }
            c.feelsC?.let { j.put("feels_c", it) }
            c.humidity?.let { j.put("humidity", it) }
            c.windKmh?.let { j.put("wind_kmh", it) }
            c.windDeg?.let { j.put("wind_deg", it) }
            c.uv?.let { j.put("uv", it) }
            c.isDay?.let { j.put("is_day", it) }
            o.put("current", j)
        }
        o.put("hourly", JSONArray(hourly.map { h ->
            JSONObject().put("time", t(h.time)).put("temp_c", h.tempC).put("condition", h.condition.wire)
                .also { j -> h.precipChance?.let { j.put("precip_chance", it) } }
        }))
        o.put("daily", JSONArray(daily.map { d ->
            JSONObject().put("date", d.date.toString()).put("high_c", d.highC).put("low_c", d.lowC).put("condition", d.condition.wire)
                .also { j ->
                    d.precipChance?.let { j.put("precip_chance", it) }
                    d.sunrise?.let { j.put("sunrise", t(it)) }
                    d.sunset?.let { j.put("sunset", t(it)) }
                }
        }))
        o.put("alerts", JSONArray(alerts.map { JSONObject().put("summary", it.summary).put("severity", it.severity) }))
        return o
    }

    fun fencedMarkdown(zone: ZoneId = ZoneId.systemDefault()): String =
        "```weather\n" + toJson(zone).toString().replace("\\/", "/") + "\n```"

    companion object {
        const val MAX_BYTES = 16384
        const val MAX_HOURLY = 24
        const val MAX_DAILY = 10
        const val MAX_ALERTS = 5
        const val MAX_NAME = 80
        const val MAX_SUMMARY = 200
        val SEVERITIES = setOf("minor", "moderate", "severe", "extreme", "unknown")
        private val ISO_OUT: DateTimeFormatter = DateTimeFormatter.ofPattern("yyyy-MM-dd'T'HH:mm:ssXXX", Locale.ROOT)
        private val TEMPERATURE = -100.0..100.0

        fun parse(text: String): WeatherBlock? = parse(text, ZoneId.systemDefault())

        /** [zone] applies to date-times without an offset (tests pass UTC). */
        fun parse(text: String, zone: ZoneId): WeatherBlock? {
            if (text.toByteArray(Charsets.UTF_8).size > MAX_BYTES) return null
            val o = runCatching {
                val tokener = JSONTokener(text)
                val value = tokener.nextValue()
                // Strict at the top: one complete object, nothing after it.
                if (value !is JSONObject || tokener.nextClean().code != 0) null else value
            }.getOrNull() ?: return null
            if (num(o.opt("v")) != 1.0) return null
            // Contract "Caps and order": drop non-objects, validate, then cap.
            val block = WeatherBlock(
                location = (o.opt("location") as? JSONObject)?.let(::parseLocation),
                current = (o.opt("current") as? JSONObject)?.let { parseCurrent(it, zone) },
                hourly = (o.opt("hourly") as? JSONArray).lenientList(MAX_HOURLY) { (it as? JSONObject)?.let { h -> parseHour(h, zone) } },
                daily = (o.opt("daily") as? JSONArray).lenientList(MAX_DAILY) { (it as? JSONObject)?.let { d -> parseDay(d, zone) } },
                alerts = (o.opt("alerts") as? JSONArray).lenientList(MAX_ALERTS) { (it as? JSONObject)?.let(::parseAlert) },
            )
            return block.takeIf { it.current != null || it.daily.isNotEmpty() }
        }

        /** Trimmed, non-blank, at most [MAX_NAME] code points. */
        fun cleanName(s: String?): String? = s?.trimmedTruncated(MAX_NAME)

        /** A finite JSON number (Boolean is not a Number; org.json may hand back Integer, Long, Double or BigDecimal). */
        internal fun num(v: Any?): Double? = (v as? Number)?.toDouble()?.takeIf { it.isFinite() }
        /** A number inside [range] as written (never clamped). */
        private fun num(v: Any?, range: ClosedFloatingPointRange<Double>): Double? = num(v)?.takeIf { it in range }
        private fun fraction(v: Any?): Double? = num(v, 0.0..1.0)
        /** Contract date-time: no date-only form; offset-less values are local time in [zone]. */
        private fun instant(v: Any?, zone: ZoneId): Instant? =
            (v as? String)?.let { parseLenientTime(it, zone, allowDateOnly = false) }?.let(Instant::ofEpochMilli)

        private fun parseLocation(o: JSONObject): Location? {
            var lat = num(o.opt("lat"), -90.0..90.0)
            var lon = num(o.opt("lon"), -180.0..180.0)
            if (lat == null || lon == null) { lat = null; lon = null }
            val name = cleanName(o.opt("name") as? String)
            if (name == null && lat == null) return null
            return Location(name, lat, lon)
        }

        private fun parseCurrent(o: JSONObject, zone: ZoneId): Current? {
            val temp = num(o.opt("temp_c"), TEMPERATURE) ?: return null
            return Current(
                time = instant(o.opt("time"), zone),
                condition = WeatherCondition.fromWire(o.opt("condition")),
                tempC = temp,
                feelsC = num(o.opt("feels_c"), TEMPERATURE),
                humidity = fraction(o.opt("humidity")),
                windKmh = num(o.opt("wind_kmh"), 0.0..500.0),
                windDeg = num(o.opt("wind_deg"), 0.0..360.0)?.let { Math.round(it).toInt() % 360 },
                uv = num(o.opt("uv"), 0.0..20.0)?.let { Math.round(it).toInt() },
                isDay = o.opt("is_day") as? Boolean,
            )
        }

        private fun parseHour(o: JSONObject, zone: ZoneId): Hour? {
            val time = instant(o.opt("time"), zone) ?: return null
            val temp = num(o.opt("temp_c"), TEMPERATURE) ?: return null
            return Hour(time, temp, fraction(o.opt("precip_chance")), WeatherCondition.fromWire(o.opt("condition")))
        }

        private fun parseDay(o: JSONObject, zone: ZoneId): Day? {
            val d = (o.opt("date") as? String)?.let(::parseLenientDate) ?: return null
            val high = num(o.opt("high_c"), TEMPERATURE) ?: return null
            val low = num(o.opt("low_c"), TEMPERATURE) ?: return null
            if (high < low) return null
            return Day(d, high, low, fraction(o.opt("precip_chance")), WeatherCondition.fromWire(o.opt("condition")),
                instant(o.opt("sunrise"), zone), instant(o.opt("sunset"), zone))
        }

        private fun parseAlert(o: JSONObject): Alert? {
            val s = (o.opt("summary") as? String)?.trimmedTruncated(MAX_SUMMARY) ?: return null
            val sev = (o.opt("severity") as? String)?.takeIf { it in SEVERITIES } ?: "unknown"
            return Alert(s, sev)
        }
    }
}
