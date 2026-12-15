package com.usesenko.app.offload

import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONObject
import java.util.concurrent.TimeUnit

object WeatherManager {
    private val client = OkHttpClient.Builder()
        .connectTimeout(5, TimeUnit.SECONDS)
        .readTimeout(8, TimeUnit.SECONDS)
        .callTimeout(12, TimeUnit.SECONDS)
        .build()

    // The caller reads this immediately after its synchronous fetch. Another
    // request on a different thread must not erase or replace that diagnostic.
    private val errors = ThreadLocal<String>()
    val lastError: String get() = errors.get().orEmpty()

    internal fun forecastUrl(latitude: Double, longitude: Double): String =
        "https://api.open-meteo.com/v1/forecast?latitude=$latitude&longitude=$longitude" +
            "&current=temperature_2m,relative_humidity_2m,apparent_temperature,precipitation,weather_code,wind_speed_10m,wind_direction_10m,is_day,uv_index" +
            "&hourly=temperature_2m,precipitation_probability,weather_code,wind_speed_10m" +
            "&daily=weather_code,temperature_2m_max,temperature_2m_min,precipitation_sum,precipitation_probability_max,sunrise,sunset" +
            "&forecast_hours=48&forecast_days=10&timezone=auto"

    fun fetchWeatherJson(latitude: Double, longitude: Double): JSONObject? {
        errors.remove()
        return try {
            val request = Request.Builder().url(forecastUrl(latitude, longitude)).build()
            client.newCall(request).execute().use { response ->
                val body = response.body?.string().orEmpty()
                if (response.isSuccessful) JSONObject(body) else {
                    errors.set("Open-Meteo API returned ${response.code}: $body")
                    null
                }
            }
        } catch (failure: Exception) {
            errors.set(failure.message ?: "unknown network error")
            null
        }
    }

    fun fetchWeather(latitude: Double, longitude: Double): String {
        val forecast = fetchWeatherJson(latitude, longitude) ?: return "Error fetching weather: $lastError"
        return WeatherText.render(forecast, latitude, longitude)
    }
}
