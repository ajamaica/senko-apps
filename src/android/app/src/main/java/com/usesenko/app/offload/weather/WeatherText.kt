package com.usesenko.app.offload

import com.usesenko.app.sandbox.offload.WeatherRows
import org.json.JSONObject

internal object WeatherText {
    fun render(value: JSONObject, latitude: Double, longitude: Double): String = buildString {
        append("=== Weather for ($latitude, $longitude) | Timezone: ${value.optString("timezone", "unknown")} ===")
        value.optJSONObject("current")?.let { current ->
            append("\n\n── Current Conditions ──")
            append("\n  Temperature: ${current.optDouble("temperature_2m")}°C")
            append("\n  Feels like:  ${current.optDouble("apparent_temperature")}°C")
            append("\n  Humidity:    ${current.optInt("relative_humidity_2m")}%")
            append("\n  Precipitation: ${current.optDouble("precipitation")} mm")
            append("\n  Wind:        ${current.optDouble("wind_speed_10m")} km/h from ${current.optInt("wind_direction_10m")}°")
            append("\n  Conditions:  ${WeatherRows.condition(current.optInt("weather_code"))}")
        }
        value.optJSONObject("hourly")?.let { hourly ->
            val times = hourly.optJSONArray("time")
            if (times != null && times.length() > 0) {
                append("\n\n── Hourly Forecast (every 3h) ──")
                for (i in 0 until times.length() step 3) {
                    append("\n  ${times.optString(i).replace('T', ' ')} | ${number(hourly, "temperature_2m", i)}°")
                    append(" | ${WeatherRows.condition(integer(hourly, "weather_code", i))}")
                    append(" | rain ${integer(hourly, "precipitation_probability", i)}% | wind ${number(hourly, "wind_speed_10m", i)} km/h")
                }
            }
        }
        value.optJSONObject("daily")?.let { daily ->
            val times = daily.optJSONArray("time")
            if (times != null && times.length() > 0) {
                append("\n\n── 10-Day Forecast ──")
                for (i in 0 until times.length()) {
                    append("\n  ${times.optString(i)} | ${number(daily, "temperature_2m_min", i)}°–${number(daily, "temperature_2m_max", i)}°")
                    append(" | ${WeatherRows.condition(integer(daily, "weather_code", i))}")
                    append(" | rain ${number(daily, "precipitation_sum", i)}mm (${integer(daily, "precipitation_probability_max", i)}%)")
                    append(" | sunrise ${sun(daily, "sunrise", i)} sunset ${sun(daily, "sunset", i)}")
                }
            }
        }
    }.trimEnd()

    private fun number(value: JSONObject, key: String, index: Int): Double = value.optJSONArray(key)?.optDouble(index) ?: 0.0
    private fun integer(value: JSONObject, key: String, index: Int): Int = value.optJSONArray(key)?.optInt(index) ?: 0
    private fun sun(value: JSONObject, key: String, index: Int): String = value.optJSONArray(key)?.optString(index)?.substringAfter('T').orEmpty()
}
