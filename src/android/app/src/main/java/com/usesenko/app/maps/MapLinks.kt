package com.usesenko.app.maps

import java.net.URLEncoder
import java.util.Locale
import kotlin.math.ln

/**
 * Pure helpers for the chat map card. External links are built only from numbers taken
 * from the map block / route file (plus a percent-encoded pin title for geo:), so no
 * model-supplied URL is ever opened.
 */
object MapLinks {
    private const val EARTH_CIRCUMFERENCE_M = 40_075_000.0

    /** Web-mercator zoom whose viewport spans roughly [spanM] metres; clamped to 2..18. */
    fun zoomForSpan(spanM: Double): Double =
        (ln(EARTH_CIRCUMFERENCE_M / spanM.coerceAtLeast(50.0)) / ln(2.0)).coerceIn(2.0, 18.0)

    /** Fixed-point coordinate text; never scientific notation, never locale separators. */
    fun coord(v: Double): String = String.format(Locale.ROOT, "%.6f", v)

    /** Google Maps directions for [route], else a search for the first pin; null when there is neither. */
    fun googleMapsUrl(block: MapBlock, route: RouteFile?): String? {
        if (route == null) {
            val p = block.pins.firstOrNull() ?: return null
            return "https://www.google.com/maps/search/?api=1&query=${coord(p.lat)},${coord(p.lon)}"
        }
        val mode = when (route.mode) { "walking" -> "walking"; "cycling" -> "bicycling"; else -> "driving" }
        return "https://www.google.com/maps/dir/?api=1&origin=${coord(route.from.lat)},${coord(route.from.lon)}" +
            "&destination=${coord(route.to.lat)},${coord(route.to.lon)}&travelmode=$mode"
    }

    /** Destination for "Open in…": the route's end, else the first pin. */
    fun target(block: MapBlock, route: RouteFile?): MapPin? = route?.to ?: block.pins.firstOrNull()

    /** geo: URI with a labelled query so the chooser's apps drop a pin at [pin]. */
    fun geoUri(pin: MapPin): String {
        val ll = "${coord(pin.lat)},${coord(pin.lon)}"
        val label = if (pin.title.isBlank()) "" else "(" + URLEncoder.encode(pin.title, "UTF-8").replace("+", "%20") + ")"
        return "geo:$ll?q=$ll$label"
    }

    /** Footer summary: "1.7 km · 7 min · Walking". */
    fun summary(route: RouteFile): String =
        String.format(Locale.getDefault(), "%.1f km · %d min · %s",
            route.distanceM / 1000.0, (route.durationS + 30) / 60, route.mode.replaceFirstChar { it.uppercase() })
}
