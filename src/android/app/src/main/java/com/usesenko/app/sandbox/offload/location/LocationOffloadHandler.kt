package com.usesenko.app.sandbox.offload

import android.content.Context
import android.location.LocationManager
import android.os.Build
import com.usesenko.app.sandbox.NativeOffloadHandler
import com.usesenko.app.sandbox.NativeOffloadRequest
import com.usesenko.app.sandbox.NativeOffloadResult
import org.json.JSONArray
import org.json.JSONObject

class LocationOffloadHandler(private val context: Context) : NativeOffloadHandler {
    override fun handle(request: NativeOffloadRequest): NativeOffloadResult {
        val argv = request.argv.drop(1)
        val args = OffloadArgs(argv, OffloadOutput.OUTPUT_FLAGS)
        if (args.hasFlag("help", "h")) return NativeOffloadResult(0, LOCATION_HELP)
        OffloadGate.enforce("location", "android-location", args, request)?.let { return it }
        val command = args.positional.firstOrNull() ?: "current"
        val result = try {
            when (command) {
                "current" -> current(args)
                "geocode" -> LocationGeocoding(context).reverse(args, argv)
                "forward" -> LocationGeocoding(context).forward(args)
                else -> NativeOffloadResult(2, "android-location: unknown subcommand '$command'\n$LOCATION_HELP")
            }
        } catch (failure: Exception) {
            NativeOffloadResult(1, "android-location: ${failure.message}\n")
        }
        return result.copy(output = OffloadOutput.formatBody(result.output.trimEnd('\n'), args) + "\n")
    }

    internal fun current(args: OffloadArgs): NativeOffloadResult {
        val access = LocationAccess(context)
        access.require()?.let { return it }
        val fix = LocationFix(context.getSystemService(Context.LOCATION_SERVICE) as LocationManager)
        if (!fix.servicesEnabled()) return locationError("location_services_disabled",
            "Location services are off on this device. Ask the user to enable Location in system settings.",
            extra = JSONObject().put("enabled_providers", JSONArray(fix.enabled)))
        val seconds = args.getInt("timeout") ?: 8
        val value = fix.acquire(seconds)
        if (value == null) {
            val manufacturer = Build.MANUFACTURER.lowercase()
            val hint = if (OsCompat.isXiaomi || OsCompat.isHuawei || manufacturer in setOf("oppo", "oneplus", "vivo"))
                " On ${OsCompat.oemLabel()} devices, disable battery optimization and enable autostart for Senko so background location stays active." else ""
            return locationError("location_unavailable_stale", "No location fix available after ${seconds}s.$hint", extra = JSONObject()
                .put("enabled_providers", JSONArray(fix.enabled)).put("has_fine_permission", access.fine()))
        }
        val body = JSONObject().put("provider", value.provider).put("latitude", value.latitude).put("longitude", value.longitude)
            .put("accuracy_meters", value.accuracy).put("timestamp_ms", value.time)
        if (value.hasAltitude()) body.put("altitude_meters", value.altitude)
        LocationGeocoding(context).summary(value.latitude, value.longitude)?.let { body.put("address", it) }
        return NativeOffloadResult(0, body.toString(2) + "\n")
    }
}
internal fun locationError(kind: String, message: String, exit: Int = 1, extra: JSONObject = JSONObject()) =
    NativeOffloadResult(exit, extra.put("error", kind).put("message", message).toString() + "\n")

/**
 * The device's current location. It asks nothing itself: [pass] is the proof that the caller's location check for its
 * own chat passed (android-maps, android-weather), so the person is asked once, for that chat.
 */
@Suppress("UNUSED_PARAMETER")
internal fun readDeviceLocation(context: Context, pass: LocationPass): MapsCommand.Loc {
    val result = try { LocationOffloadHandler(context).current(OffloadArgs(emptyList(), OffloadOutput.OUTPUT_FLAGS)) }
        catch (failure: Exception) { NativeOffloadResult(1, "") }
    return MapsCommand.classifyLocation(result.exitCode, result.output)
}
