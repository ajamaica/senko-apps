package com.usesenko.app.maps

import com.usesenko.app.managed.SenkoApiException
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.io.IOException
import java.net.URLEncoder
import kotlin.math.roundToInt

data class RouteOption(val distanceM: Int, val durationS: Int, val polyline: String, val steps: List<RouteStep>)
data class RouteResult(val mode: String, val from: MapPin, val to: MapPin, val routes: List<RouteOption>)
data class PlaceResult(val name: String, val address: String, val lat: Double, val lon: Double, val category: String)
class MapsException(val code: String, message: String) : Exception(message)

interface MapsBackend {
    fun route(from: LatLon, to: LatLon, mode: String, alternatives: Int): RouteResult
    fun search(query: String, near: LatLon?, limit: Int): List<PlaceResult>
}

private const val USER_AGENT = "SenkoMaps/1.0 (+https://senko.computer)"
private val COSTING = mapOf("driving" to "auto", "walking" to "pedestrian", "cycling" to "bicycle")

/**
 * The error for a mode no provider supports (null when [mode] is supported). Transit gets a
 * Google Maps transit link; [origin]/[destination] are "lat,lon" or already URL-encoded text.
 */
internal fun unsupportedMode(mode: String, origin: String, destination: String): MapsException? = when {
    mode in COSTING -> null
    mode == "transit" -> MapsException("unsupported_mode",
        "Transit routing is not available on Android. Offer a Google Maps transit link instead: " +
            "https://www.google.com/maps/dir/?api=1&origin=$origin&destination=$destination&travelmode=transit")
    else -> MapsException("unsupported_mode", "Unsupported --mode '$mode'. Use driving, walking or cycling.")
}

/** Parses the shared normalized route JSON (backend) and raw Valhalla JSON (direct). */
internal object MapsJson {
    fun valhallaTrip(t: JSONObject): RouteOption {
        val leg = t.getJSONArray("legs").getJSONObject(0)
        val m = leg.optJSONArray("maneuvers") ?: JSONArray()
        val steps = (0 until m.length()).map { m.getJSONObject(it) }.filter { it.optString("instruction").isNotEmpty() }
            .map { RouteStep(it.getString("instruction"), (it.optDouble("length", 0.0) * 1000).roundToInt()) }
        val s = t.getJSONObject("summary")
        return RouteOption((s.getDouble("length") * 1000).roundToInt(), s.getDouble("time").roundToInt(), leg.getString("shape"), steps)
    }

    fun normalizedRoute(o: JSONObject, from: LatLon, to: LatLon): RouteResult {
        val r = o.getJSONArray("routes")
        val routes = (0 until r.length()).map { r.getJSONObject(it) }.map { x ->
            val st = x.getJSONArray("steps")
            RouteOption(x.getInt("distance_m"), x.getInt("duration_s"), x.getString("polyline"),
                (0 until st.length()).map { st.getJSONObject(it).let { s -> RouteStep(s.getString("instruction"), s.getInt("distance_m")) } })
        }
        return RouteResult(o.getString("mode"), MapPin(from.lat, from.lon, ""), MapPin(to.lat, to.lon, ""), routes)
    }

    fun nominatim(a: JSONArray): List<PlaceResult> = (0 until a.length()).mapNotNull { i ->
        val o = a.getJSONObject(i)
        val lat = o.optString("lat").toDoubleOrNull() ?: return@mapNotNull null
        val lon = o.optString("lon").toDoubleOrNull() ?: return@mapNotNull null
        val display = o.optString("display_name")
        val name = o.optString("name").ifEmpty { display.substringBefore(",") }
        PlaceResult(name, display.removePrefix("$name, "), lat, lon, o.optString("type"))
    }

    fun normalizedSearch(o: JSONObject): List<PlaceResult> {
        val a = o.getJSONArray("results")
        return (0 until a.length()).map { a.getJSONObject(it) }.map {
            PlaceResult(it.getString("name"), it.optString("address"), it.getDouble("lat"), it.getDouble("lon"), it.optString("category"))
        }
    }
}

class NominatimThrottle(
    private val intervalMs: Long = 1000,
    private val clock: () -> Long = System::currentTimeMillis,
    private val sleep: (Long) -> Unit = Thread::sleep,
) {
    private var last = Long.MIN_VALUE / 2
    @Synchronized fun acquire() {
        val wait = last + intervalMs - clock()
        if (wait > 0) sleep(wait)
        last = clock()
    }
    companion object { val shared = NominatimThrottle() }
}

class DirectMapsBackend(
    private val http: OkHttpClient,
    private val routeBase: String = "https://valhalla1.openstreetmap.de",
    private val searchBase: String = "https://nominatim.openstreetmap.org",
    private val throttle: NominatimThrottle = NominatimThrottle.shared,
) : MapsBackend {
    private fun call(req: Request): String = try {
        http.newCall(req.newBuilder().header("User-Agent", USER_AGENT).build()).execute().use { r ->
            if (r.code == 400 && req.url.encodedPath.endsWith("/route")) throw MapsException("route_not_found", "No route found.")
            if (!r.isSuccessful) throw MapsException("upstream_error", "Maps provider error (HTTP ${r.code}).")
            r.body?.string().orEmpty()
        }
    } catch (e: IOException) {
        throw MapsException("upstream_error", "Maps provider unreachable: ${e.message}. Offer a Maps link instead.")
    }

    override fun route(from: LatLon, to: LatLon, mode: String, alternatives: Int): RouteResult {
        unsupportedMode(mode, "${from.lat},${from.lon}", "${to.lat},${to.lon}")?.let { throw it }
        val costing = COSTING.getValue(mode)
        val body = JSONObject()
            .put("locations", JSONArray().put(JSONObject().put("lat", from.lat).put("lon", from.lon)).put(JSONObject().put("lat", to.lat).put("lon", to.lon)))
            .put("costing", costing).put("alternates", alternatives.coerceIn(0, 2))
            .put("directions_options", JSONObject().put("units", "kilometers"))
        val text = call(Request.Builder().url("$routeBase/route").post(body.toString().toRequestBody("application/json".toMediaType())).build())
        val o = runCatching { JSONObject(text) }.getOrNull() ?: throw MapsException("upstream_error", "Invalid routing response.")
        val trip = o.optJSONObject("trip") ?: throw MapsException("route_not_found", "No route found.")
        val alts = o.optJSONArray("alternates") ?: JSONArray()
        val routes = try {
            listOf(MapsJson.valhallaTrip(trip)) + (0 until alts.length()).map { MapsJson.valhallaTrip(alts.getJSONObject(it).getJSONObject("trip")) }
        } catch (e: JSONException) {
            throw MapsException("upstream_error", "Invalid routing response.")
        }
        return RouteResult(mode, MapPin(from.lat, from.lon, ""), MapPin(to.lat, to.lon, ""), routes)
    }

    override fun search(query: String, near: LatLon?, limit: Int): List<PlaceResult> {
        val url = "$searchBase/search".toHttpUrl().newBuilder()
            .addQueryParameter("q", query).addQueryParameter("format", "jsonv2").addQueryParameter("limit", limit.coerceIn(1, 20).toString())
        near?.let { val d = 0.05; url.addQueryParameter("viewbox", "${it.lon - d},${it.lat + d},${it.lon + d},${it.lat - d}") }
        // A viewbox alone only biases Nominatim (worldwide results for "cafe"); bounded=1 restricts
        // to it. When nothing is inside, retry once unbounded so named far-away places still resolve.
        if (near != null) {
            val bounded = fetchPlaces(url.build().newBuilder().addQueryParameter("bounded", "1").build())
            if (bounded.isNotEmpty()) return bounded
        }
        return fetchPlaces(url.build())
    }

    private fun fetchPlaces(url: okhttp3.HttpUrl): List<PlaceResult> {
        throttle.acquire()
        val text = call(Request.Builder().url(url).build())
        return try {
            MapsJson.nominatim(runCatching { JSONArray(text) }.getOrElse { JSONArray() })
        } catch (e: JSONException) {
            throw MapsException("upstream_error", "Invalid search response.")
        }
    }
}

class SenkoMapsBackend(private val get: (String) -> String) : MapsBackend {
    private fun enc(s: String) = URLEncoder.encode(s, "UTF-8")
    private fun <T> parsed(block: () -> T): T = try {
        block()
    } catch (e: JSONException) {
        throw MapsException("upstream_error", "Invalid maps response.")
    }
    override fun route(from: LatLon, to: LatLon, mode: String, alternatives: Int): RouteResult {
        val body = get("maps/route?from=${from.lat},${from.lon}&to=${to.lat},${to.lon}&mode=${enc(mode)}&alternatives=$alternatives")
        return parsed { MapsJson.normalizedRoute(JSONObject(body), from, to) }
    }
    override fun search(query: String, near: LatLon?, limit: Int): List<PlaceResult> {
        val body = get("maps/search?q=${enc(query)}&limit=$limit" + (near?.let { "&lat=${it.lat}&lon=${it.lon}" } ?: ""))
        return parsed { MapsJson.normalizedSearch(JSONObject(body)) }
    }
}

class MapsProviderSelector(
    private val isSubscribed: () -> Boolean,
    private val proxy: MapsBackend,
    private val direct: MapsBackend,
) : MapsBackend {
    private fun <T> pick(block: (MapsBackend) -> T): T {
        val subscribed = runCatching(isSubscribed).getOrDefault(false)
        if (!subscribed) return block(direct)
        return try { block(proxy) } catch (e: Exception) {
            val fallback = e is IOException || (e is MapsException && e.code == "upstream_error") || (e is SenkoApiException && (e.status in setOf(401, 402, 429) || e.status >= 500))
            if (fallback) block(direct) else throw e
        }
    }
    override fun route(from: LatLon, to: LatLon, mode: String, alternatives: Int) = pick { it.route(from, to, mode, alternatives) }
    override fun search(query: String, near: LatLon?, limit: Int) = pick { it.search(query, near, limit) }
}

class MapsService(private val backend: MapsBackend) {
    private val latLon = Regex("""^\s*(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)\s*$""")

    private fun coordinates(place: String): LatLon? = latLon.matchEntire(place)?.let { m ->
        LatLon(m.groupValues[1].toDouble(), m.groupValues[2].toDouble())
            .takeIf { it.lat in -90.0..90.0 && it.lon in -180.0..180.0 }
    }

    /** Link-ready form of a --from/--to value: "lat,lon" for coordinates, else the URL-encoded text. */
    private fun linkPlace(place: String): String =
        coordinates(place)?.let { "${it.lat},${it.lon}" } ?: URLEncoder.encode(place.trim(), "UTF-8")

    private fun resolveNamed(place: String, which: String): Pair<LatLon, String> {
        coordinates(place)?.let { return it to place }
        val hit = backend.search(place, null, 1).firstOrNull()
            ?: throw MapsException("not_found", "Could not resolve --$which location")
        return LatLon(hit.lat, hit.lon) to hit.name
    }

    fun resolve(place: String): LatLon = resolveNamed(place, "from").first

    fun search(query: String, near: LatLon?, limit: Int): List<PlaceResult> = backend.search(query, near, limit)

    fun route(from: String, to: String, mode: String, alternatives: Int): RouteResult {
        // Before geocoding: the proxy rejects transit with a bare 400, and geocoding would be wasted.
        unsupportedMode(mode, linkPlace(from), linkPlace(to))?.let { throw it }
        val (a, aName) = resolveNamed(from, "from")
        val (b, bName) = resolveNamed(to, "to")
        val r = backend.route(a, b, mode, alternatives)
        return r.copy(from = MapPin(a.lat, a.lon, aName), to = MapPin(b.lat, b.lon, bName))
    }
}
