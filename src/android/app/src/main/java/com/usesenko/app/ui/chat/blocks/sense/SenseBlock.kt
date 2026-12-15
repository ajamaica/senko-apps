package com.usesenko.app.ui.chat.blocks.sense

import com.usesenko.app.ui.chat.blocks.agenda.blockVersionIsV1
import com.usesenko.app.ui.chat.blocks.parseLenientTime
import com.usesenko.app.ui.chat.blocks.strictJsonObject
import org.json.JSONObject
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import kotlin.math.abs
import kotlin.math.floor
import kotlin.math.sqrt

/** Readings of a ```sense block, in display order. Contract: src/shared/blocks/sense/README.md. */
enum class SenseReading(val key: String) {
    ACTIVITY("activity"),
    MOTION("motion"),
    ORIENTATION("orientation"),
    HEADING("heading_deg"),
    ALTITUDE("altitude_m"),
    PRESSURE("pressure_hpa"),
    LIGHT("light_lux"),
    PROXIMITY("proximity"),
}

/** Parsed ```sense block (native, read-only). Contract: src/shared/blocks/sense/README.md. */
data class SenseBlock(
    val timeMs: Long,
    val activity: String? = null,
    val motion: String? = null,
    val orientation: String? = null,
    val headingDeg: Int? = null,
    val pressureHpa: Double? = null,
    val altitudeM: Double? = null,
    val lightLux: Double? = null,
    val proximity: String? = null,
) {
    /** Readings present, in display order. */
    val readings: List<SenseReading>
        get() = SenseReading.values().filter { has(it) }

    fun has(reading: SenseReading): Boolean = when (reading) {
        SenseReading.ACTIVITY -> activity != null
        SenseReading.MOTION -> motion != null
        SenseReading.ORIENTATION -> orientation != null
        SenseReading.HEADING -> headingDeg != null
        SenseReading.ALTITUDE -> altitudeM != null
        SenseReading.PRESSURE -> pressureHpa != null
        SenseReading.LIGHT -> lightLux != null
        SenseReading.PROXIMITY -> proximity != null
    }

    /** The block body producers emit: `time` in [zone], numbers as given (producers round first). */
    fun toJson(zone: ZoneId = ZoneId.systemDefault()): JSONObject {
        val o = JSONObject().put("v", 1).put("time", formatTime(timeMs, zone))
        activity?.let { o.put("activity", it) }
        motion?.let { o.put("motion", it) }
        orientation?.let { o.put("orientation", it) }
        headingDeg?.let { o.put("heading_deg", it) }
        pressureHpa?.let { o.put("pressure_hpa", it) }
        altitudeM?.let { o.put("altitude_m", wholeOrDouble(it)) }
        lightLux?.let { o.put("light_lux", wholeOrDouble(it)) }
        proximity?.let { o.put("proximity", it) }
        return o
    }

    fun fencedMarkdown(zone: ZoneId = ZoneId.systemDefault()): String = "```sense\n${toJson(zone)}\n```"

    companion object {
        const val MAX_BYTES = 4096
        const val REFRESH_PROMPT = "Refresh my sensor readings."

        val ACTIVITIES = setOf("stationary", "walking", "running", "cycling", "automotive")
        val MOTIONS = setOf("still", "moving", "vigorous")
        val ORIENTATIONS = setOf("face_up", "face_down", "portrait", "portrait_upside_down", "landscape_left", "landscape_right")
        val PROXIMITIES = setOf("near", "far")

        val PRESSURE_RANGE = 300.0..1100.0
        val ALTITUDE_RANGE = -500.0..9000.0
        val LIGHT_RANGE = 0.0..200_000.0

        /** Null when [text] is not a renderable v1 block (the chat then shows a code block). */
        fun parse(text: String, zone: ZoneId = ZoneId.systemDefault()): SenseBlock? {
            val root = strictJsonObject(text, MAX_BYTES) ?: return null
            if (!root.has("v") || !blockVersionIsV1(root)) return null
            val time = (root.opt("time") as? String)?.let { parseLenientTime(it, zone, allowDateOnly = false) } ?: return null
            val block = SenseBlock(
                timeMs = time,
                activity = enumValue(root.opt("activity"), ACTIVITIES),
                motion = enumValue(root.opt("motion"), MOTIONS),
                orientation = enumValue(root.opt("orientation"), ORIENTATIONS),
                headingDeg = heading(root.opt("heading_deg")),
                pressureHpa = number(root.opt("pressure_hpa"), PRESSURE_RANGE),
                altitudeM = number(root.opt("altitude_m"), ALTITUDE_RANGE),
                lightLux = number(root.opt("light_lux"), LIGHT_RANGE),
                proximity = enumValue(root.opt("proximity"), PROXIMITIES),
            )
            return block.takeIf { it.readings.isNotEmpty() }
        }

        /** Exact, case-sensitive enum match; anything else is absent. */
        private fun enumValue(raw: Any?, allowed: Set<String>): String? = (raw as? String)?.takeIf { it in allowed }

        /** A finite JSON number in [range]; booleans and strings are not numbers. */
        private fun number(raw: Any?, range: ClosedFloatingPointRange<Double>): Double? =
            (raw as? Number)?.toDouble()?.takeIf { it.isFinite() && it in range }

        /** [0, 360] as written, rounded half away from zero, 360 → 0. */
        fun heading(raw: Any?): Int? {
            val v = number(raw, 0.0..360.0) ?: return null
            return Math.round(v).toInt() % 360
        }

        /** Orientation from the up vector (opposite to gravity, device coordinates). Contract "Classification". */
        fun orientation(x: Double, y: Double, z: Double): String? {
            if (!x.isFinite() || !y.isFinite() || !z.isFinite()) return null
            val n = sqrt(x * x + y * y + z * z)
            if (n == 0.0 || !n.isFinite()) return null
            val ux = x / n
            val uy = y / n
            val uz = z / n
            return when {
                abs(uz) >= 0.8 -> if (uz > 0) "face_up" else "face_down"
                abs(uy) >= abs(ux) -> if (uy > 0) "portrait" else "portrait_upside_down"
                else -> if (ux > 0) "landscape_left" else "landscape_right"
            }
        }

        /** Motion from the RMS of user acceleration in m/s². Contract "Classification". */
        fun motion(rms: Double): String? = when {
            !rms.isFinite() || rms < 0 -> null
            rms < 0.2 -> "still"
            rms < 4.0 -> "moving"
            else -> "vigorous"
        }

        private val POINTS = listOf("N", "NE", "E", "SE", "S", "SW", "W", "NW")

        /** Eight-wind compass point for a heading in degrees. */
        fun compassPoint(heading: Double): String = POINTS[Math.floorMod(floor((heading + 22.5) / 45).toInt(), 8)]

        /** `yyyy-MM-dd'T'HH:mm:ss±HH:MM` (`Z` for UTC) in [zone]. */
        fun formatTime(ms: Long, zone: ZoneId): String =
            DateTimeFormatter.ofPattern("yyyy-MM-dd'T'HH:mm:ssXXX").format(Instant.ofEpochMilli(ms).atZone(zone))

        private fun wholeOrDouble(v: Double): Any = if (v == floor(v) && abs(v) < 1e15) v.toLong() else v
    }
}
