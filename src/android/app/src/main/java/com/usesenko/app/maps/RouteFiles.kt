package com.usesenko.app.maps

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.UUID

data class RouteStep(val instruction: String, val distanceM: Int)

data class RouteFile(
    val id: String, val mode: String, val distanceM: Int, val durationS: Int, val polyline: String,
    val from: MapPin, val to: MapPin, val steps: List<RouteStep>,
) {
    fun toJson(): JSONObject = JSONObject().put("v", 1).put("id", id).put("mode", mode)
        .put("distance_m", distanceM).put("duration_s", durationS).put("polyline", polyline)
        .put("from", from.toJson()).put("to", to.toJson())
        .put("steps", JSONArray(steps.map { JSONObject().put("instruction", it.instruction).put("distance_m", it.distanceM) }))

    companion object {
        fun fromJson(o: JSONObject): RouteFile? = runCatching {
            val steps = o.getJSONArray("steps").let { a ->
                (0 until a.length()).map { a.getJSONObject(it).let { s -> RouteStep(s.getString("instruction"), s.getInt("distance_m")) } }
            }
            RouteFile(o.getString("id"), o.getString("mode"), o.getInt("distance_m"), o.getInt("duration_s"),
                o.getString("polyline"), requireNotNull(MapPin.fromJson(o.getJSONObject("from"))),
                requireNotNull(MapPin.fromJson(o.getJSONObject("to"))), steps)
        }.getOrNull()
    }
}

/**
 * Route files at `<filesDir>/chat-maps/<id>.json`, referenced as senko://maps/<id>.json.
 *
 * App-private and host-side only: not under the rootfs (so it survives rootfs resets and is
 * readable before the Linux runtime boots, e.g. chat history after a cold start) and not bind-mounted into
 * the sandbox (so the agent cannot rewrite routes). android-maps writes here from the host.
 */
object RouteFiles {
    private const val DIR_NAME = "chat-maps"
    private const val MAX_FILE_BYTES = 2_000_000L

    fun hostDir(context: Context): File = hostDir(context.filesDir)

    /** Pure function of [filesDir]; independent of SandboxKernel boot state. */
    fun hostDir(filesDir: File): File = File(filesDir, DIR_NAME)

    fun newId(): String = "r_" + UUID.randomUUID().toString().replace("-", "").take(12)

    fun write(dir: File, route: RouteFile): String {
        val ref = "senko://maps/${route.id}.json"
        require(MapBlock.isValidRef(ref)) { "invalid route id" }
        dir.mkdirs()
        val tmp = File(dir, "${route.id}.json.tmp")
        tmp.writeText(route.toJson().toString())
        check(tmp.renameTo(File(dir, "${route.id}.json"))) { "rename failed" }
        return ref
    }

    fun read(dir: File, ref: String): RouteFile? {
        if (!MapBlock.isValidRef(ref)) return null
        val f = File(dir, ref.removePrefix("senko://maps/"))
        if (!f.isFile || f.length() > MAX_FILE_BYTES) return null
        return runCatching { RouteFile.fromJson(JSONObject(f.readText())) }.getOrNull()
    }
}
