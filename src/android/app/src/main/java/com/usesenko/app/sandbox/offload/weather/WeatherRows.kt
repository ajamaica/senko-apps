package com.usesenko.app.sandbox.offload

import org.json.JSONArray
import org.json.JSONObject

internal object WeatherRows {
    fun current(json: JSONObject): JSONObject {
        val value = json.optJSONObject("current") ?: return JSONObject()
        return JSONObject().put("temperature", value.optDouble("temperature_2m"))
            .put("temperature_unit", "°C").put("wind_speed_unit", "km/h")
            .put("humidity", value.optInt("relative_humidity_2m"))
            .put("wind_speed", value.optDouble("wind_speed_10m"))
            .put("wind_direction", value.optInt("wind_direction_10m"))
            .put("time", value.optString("time"))
            .put("feels_like", value.optDouble("apparent_temperature"))
            .put("precipitation_mm", value.optDouble("precipitation"))
            .put("conditions", condition(value.optInt("weather_code"))).put("weather_code", value.optInt("weather_code"))
    }

    fun hourly(json: JSONObject, limit: Int): JSONArray = rows(json.optJSONObject("hourly"), limit) { row, value, i ->
        fun num(key: String) = value.optJSONArray(key)?.optDouble(i, 0.0) ?: 0.0
        val code = value.optJSONArray("weather_code")?.optInt(i) ?: 0
        row.put("temperature", num("temperature_2m")).put("precipitation_probability", num("precipitation_probability"))
            .put("wind_speed", num("wind_speed_10m")).put("weather_code", code).put("conditions", condition(code))
    }

    fun daily(json: JSONObject, limit: Int): JSONArray = rows(json.optJSONObject("daily"), limit, "date") { row, value, i ->
        fun num(key: String) = value.optJSONArray(key)?.optDouble(i, 0.0) ?: 0.0
        val code = value.optJSONArray("weather_code")?.optInt(i) ?: 0
        row.put("temperature_max", num("temperature_2m_max")).put("temperature_min", num("temperature_2m_min"))
            .put("precipitation_probability_max", num("precipitation_probability_max")).put("precipitation_sum_mm", num("precipitation_sum"))
            .put("sunrise", value.optJSONArray("sunrise")?.optString(i).orEmpty())
            .put("sunset", value.optJSONArray("sunset")?.optString(i).orEmpty())
            .put("weather_code", code).put("conditions", condition(code))
    }

    private fun rows(value: JSONObject?, limit: Int, timeKey: String = "time", fill: (JSONObject, JSONObject, Int) -> Unit): JSONArray {
        val result = JSONArray()
        val times = value?.optJSONArray("time") ?: return result
        for (i in 0 until minOf(times.length(), limit)) {
            val row = JSONObject().put(timeKey, times.optString(i))
            fill(row, value, i)
            result.put(row)
        }
        return result
    }

    internal fun condition(code: Int): String = names[code] ?: "Unknown (code $code)"
    private val names = mapOf(
        0 to "Clear sky", 1 to "Mainly clear", 2 to "Partly cloudy", 3 to "Overcast",
        45 to "Foggy", 48 to "Depositing rime fog", 51 to "Light drizzle", 53 to "Moderate drizzle", 55 to "Dense drizzle",
        56 to "Light freezing drizzle", 57 to "Dense freezing drizzle", 61 to "Slight rain", 63 to "Moderate rain", 65 to "Heavy rain",
        66 to "Light freezing rain", 67 to "Heavy freezing rain", 71 to "Slight snow", 73 to "Moderate snow", 75 to "Heavy snow",
        77 to "Snow grains", 80 to "Slight rain showers", 81 to "Moderate rain showers", 82 to "Violent rain showers",
        85 to "Slight snow showers", 86 to "Heavy snow showers", 95 to "Thunderstorm", 96 to "Thunderstorm with slight hail", 99 to "Thunderstorm with heavy hail"
    )
}
