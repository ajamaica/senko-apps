package com.usesenko.app.sandbox.offload

import android.content.Context
import android.location.Address
import android.location.Geocoder
import com.usesenko.app.sandbox.NativeOffloadResult
import org.json.JSONObject
import java.util.Locale

@Suppress("DEPRECATION")
internal class LocationGeocoding(private val context: Context) {
    fun summary(lat: Double, lon: Double): String? = runCatching {
        val address = Geocoder(context, Locale.getDefault()).getFromLocation(lat, lon, 1)?.firstOrNull() ?: return@runCatching null
        listOf(address.thoroughfare, address.subLocality, address.locality, address.adminArea, address.countryName)
            .filterNot { it.isNullOrBlank() }.joinToString(", ").takeIf { it.isNotEmpty() }
    }.getOrNull()

    fun reverse(args: OffloadArgs, argv: List<String>): NativeOffloadResult {
        // Numeric positional tokens keep their sign instead of being parsed as flags.
        val positional = argv.drop(1).take(2).map { it.toDoubleOrNull() }.takeIf { it.size == 2 && it.all { number -> number != null } }.orEmpty()
        val lat = args.getDouble("lat") ?: positional.getOrNull(0)
        val lon = args.getDouble("lon", "lng") ?: positional.getOrNull(1)
        if (lat == null || lon == null) return NativeOffloadResult(2,
            "android-location geocode: --lat <lat> --lon <lon> required (positional <lat> <lon> also accepted)\n")
        return try {
            val address = Geocoder(context, Locale.getDefault()).getFromLocation(lat, lon, 1)?.firstOrNull()
            NativeOffloadResult(0, if (address == null) "No address found for ($lat, $lon).\n" else lines(address).joinToString("\n") + "\n")
        } catch (failure: Exception) {
            locationError("geocoder_unavailable", "Reverse geocoding failed: ${failure.message}. This device may lack a geocoder backend.")
        }
    }

    fun forward(args: OffloadArgs): NativeOffloadResult {
        val query = args.get("address")?.takeIf { it.isNotBlank() }
            ?: return NativeOffloadResult(2, "android-location forward: --address <addr> is required\n")
        if (!Geocoder.isPresent()) return locationError("geocoder_unavailable",
            "No geocoder backend is registered on this device. Common on Huawei HMS-only devices and some stripped China ROMs. Forward geocoding requires Google Play Services or an OEM-equivalent provider.")
        return try {
            val address = Geocoder(context, Locale.getDefault()).getFromLocationName(query, 1)?.firstOrNull()
                ?: return locationError("no_match", "No coordinates found for address '$query'. Check the address spelling, or pass coordinates directly (--lat/--lon via geocode).",
                    extra = JSONObject().put("address", query))
            val body = JSONObject().put("latitude", address.latitude).put("longitude", address.longitude).put("query", query)
                .put("address", lines(address).joinToString(", "))
            mapOf("locality" to address.locality, "admin_area" to address.adminArea, "country" to address.countryName, "postal_code" to address.postalCode)
                .forEach { (key, value) -> if (!value.isNullOrBlank()) body.put(key, value) }
            NativeOffloadResult(0, body.toString(2) + "\n")
        } catch (failure: Exception) {
            locationError("geocoder_failed", "Forward geocoding failed: ${failure.message}", extra = JSONObject().put("address", query))
        }
    }

    private fun lines(address: Address) = (0..address.maxAddressLineIndex).mapNotNull { address.getAddressLine(it) }
}
