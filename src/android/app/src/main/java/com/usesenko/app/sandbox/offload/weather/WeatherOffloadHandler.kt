package com.usesenko.app.sandbox.offload

import android.content.Context
import android.location.Geocoder
import android.telephony.TelephonyManager
import com.usesenko.app.offload.WeatherManager
import com.usesenko.app.sandbox.NativeOffloadHandler
import com.usesenko.app.sandbox.NativeOffloadRequest
import com.usesenko.app.sandbox.NativeOffloadResult
import com.usesenko.app.weather.OpenMeteoWeatherBlock
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.time.ZoneId
import java.util.Locale

class WeatherOffloadHandler internal constructor(private val context: Context, private val deviceLocation: (LocationPass) -> MapsCommand.Loc) : NativeOffloadHandler {
    constructor(context: Context) : this(context, { pass -> readDeviceLocation(context, pass) })
    override fun handle(request: NativeOffloadRequest): NativeOffloadResult {
        val argv = request.argv.drop(1)
        val args = OffloadArgs(argv, OffloadOutput.OUTPUT_FLAGS + setOf("block"))
        if (args.hasFlag("help", "h")) return NativeOffloadResult(0, WEATHER_HELP)
        fun output(body: String, code: Int = 0) = NativeOffloadResult(code, OffloadOutput.formatBody(body.trimEnd('\n'), args) + "\n")
        fun failed(message: String) = fetchError(message).let { output(it.output, it.exitCode) }
        val command = args.positional.firstOrNull()
        val structured = command in setOf("current", "hourly", "daily", "alerts", "report")
        if (!structured) {
            val tokens = if (argv.take(2).all { it.toDoubleOrNull() != null } && argv.size >= 2) argv.take(2) else args.positional
            if (tokens.size < 2) return NativeOffloadResult(2, WEATHER_HELP)
            val lat = tokens[0].toDoubleOrNull(); val lon = tokens[1].toDoubleOrNull()
            if (lat == null || lon == null) return NativeOffloadResult(2, "android-weather: <latitude> and <longitude> must be numeric\n")
            if (lat !in -90.0..90.0) return NativeOffloadResult(2, "android-weather: latitude out of range\n")
            if (lon !in -180.0..180.0) return NativeOffloadResult(2, "android-weather: longitude out of range\n")
            return try {
                // fetchWeather reports a failed request as text instead of throwing.
                val text = WeatherManager.fetchWeather(lat, lon)
                if (text.startsWith("Error")) failed(text) else output(text)
            } catch (failure: Exception) { failed(failure.message ?: "Weather request failed") }
        }
        val coords = WeatherCommand.resolveCoordinates(args, command!!) {
            // Only the forms without coordinates read the device location; they ask under Location for this chat.
            LocationPass.check("android-weather", request)?.let(deviceLocation) ?: MapsCommand.Loc.Denied
        }
        if (coords is WeatherCommand.Coords.Error) return output(coords.body, coords.exitCode)
        coords as WeatherCommand.Coords.Ok
        val json = try { WeatherManager.fetchWeatherJson(coords.lat, coords.lon) } catch (failure: Exception) {
            return failed(failure.message ?: "Weather request failed")
        } ?: return failed(WeatherManager.lastError)
        val hours = (args.getInt("hours") ?: 24).coerceIn(1, 48)
        val days = (args.getInt("days") ?: 7).coerceIn(1, 10)
        val body = try {
            when (command) {
                "current" -> WeatherRows.current(json)
                "hourly" -> WeatherRows.hourly(json, hours).let { JSONObject().put("hourly", it).put("count", it.length()) }
                "daily" -> WeatherRows.daily(json, days).let { JSONObject().put("daily", it).put("count", it.length()) }
                "alerts" -> JSONObject().put("alerts", JSONArray()).put("count", 0).put("note", ALERT_NOTE)
                else -> JSONObject().put("current", WeatherRows.current(json)).put("hourly", WeatherRows.hourly(json, hours))
                    .put("daily", WeatherRows.daily(json, days)).put("alerts", JSONArray())
                    .put("location", JSONObject().put("latitude", coords.lat).put("longitude", coords.lon).put("timezone", json.optString("timezone", "unknown")))
                    .apply { if (args.hasFlag("block")) {
                        val name = WeatherCommand.blockName(args.get("label")) { place(coords.lat, coords.lon) }
                        val zone = runCatching { ZoneId.of(json.optString("timezone")) }.getOrDefault(ZoneId.systemDefault())
                        put("weather_block", OpenMeteoWeatherBlock.build(json, coords.lat, coords.lon, name)?.fencedMarkdown(zone).orEmpty())
                    } }
            }
        } catch (_: JSONException) {
            return output(JSONObject().put("error", "weather_invalid_response")
                .put("message", "Weather service returned incomplete or invalid current conditions.").put("endpoint", "api.open-meteo.com").toString(), 1)
        }
        return output(body.toString(2))
    }

    @Suppress("DEPRECATION")
    private fun place(lat: Double, lon: Double): String? = runCatching {
        if (!Geocoder.isPresent()) return@runCatching null
        val address = Geocoder(context, Locale.getDefault()).getFromLocation(lat, lon, 1)?.firstOrNull()
        listOf(address?.locality, address?.subAdminArea, address?.adminArea).firstOrNull { !it.isNullOrBlank() }
    }.getOrNull()

    private fun fetchError(message: String): NativeOffloadResult {
        val body = JSONObject().put("error", "weather_fetch_failed").put("message", message).put("endpoint", "api.open-meteo.com")
        val china = Locale.getDefault().country.equals("CN", true) || runCatching {
            val phone = context.getSystemService(Context.TELEPHONY_SERVICE) as? TelephonyManager
            (phone?.simOperator ?: phone?.networkOperator.orEmpty()).startsWith("460")
        }.getOrDefault(false)
        if (china) body.put("hint", "api.open-meteo.com is hosted in Europe and may time out from Chinese mobile networks. Ask the user to retry on Wi-Fi, or use a CN-resident weather service (e.g. QWeather / 和风天气) when available.")
        return NativeOffloadResult(1, body.toString() + "\n")
    }
}
private const val ALERT_NOTE = "Open-Meteo does not provide weather alerts. For severe-weather alerts use a region-specific service (e.g. NWS in the US, JMA in Japan, NMC in China)."
