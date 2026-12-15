package com.usesenko.app.sandbox.offload

import org.json.JSONObject

/** Pure argument handling for android-weather (tested). Contract: src/shared/blocks/weather/README.md. */
internal object WeatherCommand {
    sealed class Coords {
        data class Ok(val lat: Double, val lon: Double, val fromDevice: Boolean) : Coords()
        /** [body] is printed through OffloadOutput.formatBody by the handler. */
        data class Error(val exitCode: Int, val body: String) : Coords()
    }

    /** Whether [raw] (the arguments after the command name) reads the device location: a report without coordinates. */
    fun readsDeviceLocation(raw: List<String>): Boolean {
        val args = OffloadArgs(raw, OffloadOutput.OUTPUT_FLAGS + setOf("block"))
        if (args.hasFlag("help", "h")) return false
        val command = args.positional.firstOrNull() ?: return false
        if (command !in setOf("current", "hourly", "daily", "alerts", "report")) return false
        return args.get("lat", "lon", "lng") == null && !args.hasFlag("lat", "lon", "lng")
    }

    /** Both --lat and --lon (or --lng) → those; neither → the device location (same flow as android-maps). */
    fun resolveCoordinates(args: OffloadArgs, sub: String, locate: () -> MapsCommand.Loc): Coords {
        val lat = args.getDouble("lat")
        val lon = args.getDouble("lon", "lng")
        if (lat != null && lon != null) {
            if (lat !in -90.0..90.0) return Coords.Error(2, "android-weather: latitude out of range\n")
            if (lon !in -180.0..180.0) return Coords.Error(2, "android-weather: longitude out of range\n")
            return Coords.Ok(lat, lon, fromDevice = false)
        }
        // A half-given or unparsable pair must not silently fall back to the device location.
        if (args.get("lat", "lon", "lng") != null || args.hasFlag("lat", "lon", "lng")) {
            return Coords.Error(2, "android-weather $sub: --lat and --lon must both be numbers (omit both to use the device location)\n")
        }
        return when (val loc = locate()) {
            is MapsCommand.Loc.Found -> Coords.Ok(loc.at.lat, loc.at.lon, fromDevice = true)
            MapsCommand.Loc.Denied -> Coords.Error(1, JSONObject().put("error", "location_denied")
                .put("message", "Location permission denied. Ask the user for a city, or pass --lat/--lon.").toString())
            MapsCommand.Loc.Unavailable -> Coords.Error(1, JSONObject().put("error", "location_unavailable")
                .put("message", "Could not determine the device location. Pass --lat/--lon.").toString())
        }
    }

    /** `--label` wins; otherwise [place] (reverse geocoding) is asked. */
    fun blockName(label: String?, place: () -> String?): String? =
        label?.trim()?.takeIf { it.isNotEmpty() } ?: place()?.trim()?.takeIf { it.isNotEmpty() }
}
