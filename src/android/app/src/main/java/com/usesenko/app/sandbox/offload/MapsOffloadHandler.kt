package com.usesenko.app.sandbox.offload

import android.content.Context
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.managed.SenkoApiClient
import com.usesenko.app.managed.SenkoApiException
import com.usesenko.app.maps.DirectMapsBackend
import com.usesenko.app.maps.LatLon
import com.usesenko.app.maps.MapBlock
import com.usesenko.app.maps.MapPin
import com.usesenko.app.maps.MapsException
import com.usesenko.app.maps.MapsProviderSelector
import com.usesenko.app.maps.MapsService
import com.usesenko.app.maps.PlaceResult
import com.usesenko.app.maps.RouteFile
import com.usesenko.app.maps.RouteFiles
import com.usesenko.app.maps.RouteResult
import com.usesenko.app.maps.SenkoMapsBackend
import com.usesenko.app.sandbox.NativeOffloadHandler
import com.usesenko.app.sandbox.NativeOffloadRequest
import com.usesenko.app.sandbox.NativeOffloadResult
import kotlinx.coroutines.runBlocking
import okhttp3.OkHttpClient
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.TimeUnit
import kotlin.math.roundToInt

/** Pure output shaping shared with tests. Contract: src/shared/maps/README.md. */
internal object MapsCommand {
    private fun km(m: Int) = (m / 10.0).roundToInt() / 100.0
    private fun minutes(s: Int) = (s / 6.0).roundToInt() / 10.0

    fun routeOutput(r: RouteResult, persist: (RouteFile) -> String?): JSONObject {
        val first = r.routes.first()
        val from = r.from.copy(title = r.from.title.take(MapBlock.MAX_TITLE), symbol = "circle")
        val to = r.to.copy(title = r.to.title.take(MapBlock.MAX_TITLE), symbol = "flag")
        val refs = r.routes.take(MapBlock.MAX_ROUTES).mapNotNull { opt ->
            persist(RouteFile(RouteFiles.newId(), r.mode, opt.distanceM, opt.durationS, opt.polyline, from, to, opt.steps))
        }
        val block = if (refs.isEmpty()) "" else MapBlock(refs, listOf(from, to), null, "standard").fencedMarkdown()
        return JSONObject()
            .put("distance_km", km(first.distanceM)).put("duration_minutes", minutes(first.durationS))
            .put("steps", JSONArray(first.steps.map { JSONObject().put("instruction", it.instruction).put("distance_m", it.distanceM) }))
            .put("alternatives", JSONArray(r.routes.drop(1).take(2).map {
                JSONObject().put("distance_km", km(it.distanceM)).put("duration_minutes", minutes(it.durationS))
            }))
            .put("route_refs", JSONArray(refs))
            .put("map_block", block)
    }

    sealed class Loc {
        data class Found(val at: LatLon) : Loc()
        object Denied : Loc()
        object Unavailable : Loc()
    }

    /** Classifies an `android-location current` result. 77 = permission denied/timeout, 126 = OffloadGate denial. */
    fun classifyLocation(exitCode: Int, output: String): Loc {
        if (exitCode == 77 || exitCode == 126) return Loc.Denied
        if (exitCode != 0) return Loc.Unavailable
        return runCatching {
            JSONObject(output.trim()).let { Loc.Found(LatLon(it.getDouble("latitude"), it.getDouble("longitude"))) }
        }.getOrElse { Loc.Unavailable }
    }

    /** The proxy rejects --limit outside 1..20 (422); clamp so both providers behave the same. */
    fun searchLimit(raw: Int?): Int = (raw ?: 10).coerceIn(1, 20)

    fun searchOutput(query: String, results: List<PlaceResult>, locationUsed: Boolean = true): JSONObject {
        val pins = results.map { MapPin(it.lat, it.lon, it.name, it.address.ifEmpty { null }) }
        return JSONObject().put("query", query).put("count", results.size).put("location_used", locationUsed)
            .put("results", JSONArray(results.map {
                JSONObject().put("name", it.name).put("address", it.address).put("lat", it.lat).put("lon", it.lon).put("category", it.category)
            }))
            .put("map_block", MapBlock.fitting(pins)?.fencedMarkdown() ?: "")
    }
}

/**
 * android-maps — search, route, eta. Mirrors apple-maps (NativeOffloads/MapsOffload.m) flags and output.
 * Subscribers route through the Senko backend; everyone else calls FOSSGIS Valhalla/Nominatim directly.
 *
 * `handle` runs on the offload IPC worker thread (never main), so bridging suspend calls with
 * runBlocking is safe (same as OffloadGate / LocationOffloadHandler).
 */
class MapsOffloadHandler internal constructor(private val context: Context, private val deviceLocation: (LocationPass) -> MapsCommand.Loc) : NativeOffloadHandler {
    constructor(context: Context) : this(context, { pass -> readDeviceLocation(context, pass) })
    private val service by lazy {
        val http = OkHttpClient.Builder().callTimeout(30, TimeUnit.SECONDS).build()
        val api = SenkoApiClient.get(context)
        val subscribed = SubscriptionCache(load = { runBlocking { api.billingAccount().subscriptionActive } })
        MapsService(MapsProviderSelector(subscribed::get, SenkoMapsBackend { path -> runBlocking { api.mapsGet(path) } }, DirectMapsBackend(http)))
    }

    override fun handle(request: NativeOffloadRequest): NativeOffloadResult {
        val args = OffloadArgs(request.argv.drop(1), booleanFlags = setOf("alternatives"))
        if (args.hasFlag("h", "help") || args.positional.isEmpty()) return NativeOffloadResult(0, HELP)
        val pass = LocationPass.check("android-maps", request) ?: return OffloadGate.refusal(args, "android-maps")
        val sub = args.positional.first()
        return try {
            val data = when (sub) {
                "search" -> search(args, pass)
                "route" -> route(args, persist = true)
                "eta" -> route(args, persist = false).let {
                    JSONObject().put("distance_km", it.get("distance_km")).put("duration_minutes", it.get("duration_minutes"))
                }
                else -> return NativeOffloadResult(2, "android-maps: unknown command '$sub'. Valid commands: search, route, eta.\n$HELP")
            }
            ok(sub, data, args)
        } catch (e: MapsException) {
            err(sub, e.code, e.message ?: e.code, args)
        } catch (e: SenkoApiException) {
            AppLogger.warning(TAG, "proxy error status=${e.status} code=${e.code}")
            err(sub, e.code, "Maps service error (${e.code}).", args)
        } catch (e: Throwable) {
            AppLogger.warning(TAG, "uncaught: ${e::class.java.simpleName}: ${e.message}")
            err(sub, "internal_error", "android-maps failed unexpectedly.", args)
        }
    }

    private fun search(args: OffloadArgs, pass: LocationPass): JSONObject {
        val query = args.get("query") ?: throw MapsException("invalid_args", "Required: --query")
        var near = args.getDouble("lat")?.let { lat -> args.getDouble("lon", "lng")?.let { LatLon(lat, it) } }
        if (near == null) {
            when (val loc = deviceLocation(pass)) {
                is MapsCommand.Loc.Found -> near = loc.at
                MapsCommand.Loc.Denied -> throw MapsException("location_denied",
                    "Location permission denied. Ask the user for a place name or city, or pass --lat/--lon.")
                MapsCommand.Loc.Unavailable -> {}
            }
        }
        val results = service.search(query, near, MapsCommand.searchLimit(args.getInt("limit")))
        return MapsCommand.searchOutput(query, results, locationUsed = near != null)
    }

    private fun route(args: OffloadArgs, persist: Boolean): JSONObject {
        val from = args.get("from") ?: throw MapsException("invalid_args", "Required: --from, --to")
        val to = args.get("to") ?: throw MapsException("invalid_args", "Required: --from, --to")
        val mode = args.get("mode") ?: "driving"
        val alternatives = if (persist && args.hasFlag("alternatives")) 2 else 0
        val result = service.route(from, to, mode, alternatives)
        if (result.routes.isEmpty()) throw MapsException("route_not_found", "No route found.")
        val dir = RouteFiles.hostDir(context)
        return MapsCommand.routeOutput(result) { file ->
            if (!persist) null else runCatching { RouteFiles.write(dir, file) }
                .onFailure { AppLogger.warning(TAG, "persist failed: ${it.message}") }.getOrNull()
        }
    }

    private fun ok(action: String, data: JSONObject, args: OffloadArgs) = NativeOffloadResult(0,
        OffloadOutput.formatBody(JSONObject().put("ok", true).put("tool", "android-maps").put("action", action).put("data", data).toString(2), args) + "\n")

    private fun err(action: String, code: String, message: String, args: OffloadArgs) = NativeOffloadResult(if (code == "invalid_args") 2 else 1,
        OffloadOutput.formatBody(JSONObject().put("ok", false).put("tool", "android-maps").put("action", action)
            .put("error", JSONObject().put("code", code).put("message", message)).toString(2), args) + "\n")

    companion object {
        private const val TAG = "MapsOffload"
        private val HELP = """
            android-maps - Search places, get directions, and estimate travel times

            USAGE:
              android-maps <command> [options]

            COMMANDS:
              search      Search for places and points of interest
              route       Get directions between two points
              eta         Get estimated travel time

            SEARCH OPTIONS:
              --query <text>       Search query (required)
              --lat/--lon <deg>    Center (default: current location)
              --limit <N>          Maximum results, 1-20 (default 10)

            ROUTE / ETA OPTIONS:
              --from <addr|lat,lon>  Origin (required)
              --to <addr|lat,lon>    Destination (required)
              --mode <mode>          driving, walking, cycling (default driving). Transit is not supported.
              --alternatives         Also return up to 2 alternative routes (route only)

            OUTPUT (route/search):
              map_block   A ```map fenced block. Paste it verbatim into your reply to show
                          an interactive map with the route/pins in chat.
        """.trimIndent() + "\n"
    }
}

/**
 * Caches the subscription flag: successes for 5 minutes, failures (offline/signed out) as `false`
 * for 60 seconds so a single command doesn't repeat failing /billing/account calls.
 */
internal class SubscriptionCache(
    private val clock: () -> Long = System::currentTimeMillis,
    private val load: () -> Boolean,
) {
    private var value: Boolean? = null
    private var expiresAt = 0L

    @Synchronized fun get(): Boolean {
        val now = clock()
        value?.takeIf { now < expiresAt }?.let { return it }
        return try {
            load().also { value = it; expiresAt = now + SUCCESS_TTL_MS }
        } catch (_: Exception) {
            value = false; expiresAt = now + FAILURE_TTL_MS
            false
        }
    }

    companion object {
        const val SUCCESS_TTL_MS = 300_000L
        const val FAILURE_TTL_MS = 60_000L
    }
}
