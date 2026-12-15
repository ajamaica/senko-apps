package com.usesenko.app.maps

import com.usesenko.app.ui.chat.blocks.lenientList
import org.json.JSONArray
import org.json.JSONObject

/** Strict typed accessors: org.json's opt* getters coerce (number to string, string to number); these do not. */
private fun JSONObject.strictNumber(key: String): Double? =
    (opt(key) as? Number)?.toDouble()?.takeIf { it.isFinite() }

/** The raw value, or null when the key is absent or JSON null. */
private fun JSONObject.present(key: String): Any? = opt(key)?.takeIf { it != JSONObject.NULL }

data class MapPin(val lat: Double, val lon: Double, val title: String, val subtitle: String? = null, val symbol: String? = null) {
    fun toJson(): JSONObject = JSONObject().put("lat", lat).put("lon", lon).put("title", title).also { o ->
        subtitle?.let { o.put("subtitle", it) }; symbol?.let { o.put("symbol", it) }
    }

    companion object {
        /** Returns null (pin dropped) when lat/lon are not in-range numbers or title/subtitle/symbol are present but not strings. */
        fun fromJson(o: JSONObject): MapPin? {
            val lat = o.strictNumber("lat") ?: return null
            val lon = o.strictNumber("lon") ?: return null
            if (lat !in -90.0..90.0 || lon !in -180.0..180.0) return null
            val title = o.present("title").let { if (it == null) "" else it as? String ?: return null }
            val subtitle = o.present("subtitle")?.let { it as? String ?: return null }
            val symbol = o.present("symbol")?.let { it as? String ?: return null }
            return MapPin(lat, lon, title.take(MapBlock.MAX_TITLE), subtitle?.take(MapBlock.MAX_TITLE), symbol)
        }
    }
}

data class MapCamera(val lat: Double, val lon: Double, val spanM: Double) {
    companion object {
        const val MIN_SPAN_M = 10.0
        const val MAX_SPAN_M = 20_000_000.0
        const val DEFAULT_SPAN_M = 2000.0

        fun fromJson(c: JSONObject): MapCamera? {
            val lat = c.strictNumber("lat") ?: return null
            val lon = c.strictNumber("lon") ?: return null
            val span = if (c.present("span_m") == null) DEFAULT_SPAN_M else c.strictNumber("span_m") ?: return null
            if (lat !in -90.0..90.0 || lon !in -180.0..180.0 || span !in MIN_SPAN_M..MAX_SPAN_M) return null
            return MapCamera(lat, lon, span)
        }
    }
}

/** Parsed ```map fenced block. Contract and limits: src/shared/maps/README.md. */
data class MapBlock(val routes: List<String>, val pins: List<MapPin>, val camera: MapCamera?, val style: String) {

    /** The JSON between the fences; this is what [MAX_BYTES] measures. */
    internal fun body(): String {
        val o = JSONObject().put("style", style)
        if (routes.isNotEmpty()) o.put("routes", JSONArray(routes))
        if (pins.isNotEmpty()) o.put("pins", JSONArray(pins.map { it.toJson() }))
        camera?.let { o.put("camera", JSONObject().put("lat", it.lat).put("lon", it.lon).put("span_m", it.spanM)) }
        return o.toString().replace("\\/", "/")
    }

    fun fencedMarkdown(): String = "```map\n${body()}\n```"

    companion object {
        const val MAX_ROUTES = 3; const val MAX_PINS = 50; const val MAX_TITLE = 80; const val MAX_BYTES = 16384
        private val REF = Regex("""^senko://maps/r_[0-9a-f]{12}\.json$""")
        private val STYLES = setOf("standard", "satellite", "hybrid")

        fun isValidRef(ref: String) = REF.matches(ref)

        fun parse(text: String): MapBlock? {
            if (text.toByteArray(Charsets.UTF_8).size > MAX_BYTES) return null
            val o = runCatching { JSONObject(text.trim()) }.getOrNull() ?: return null
            val routes = o.optJSONArray("routes").lenientList(MAX_ROUTES) { (it as? String)?.takeIf(::isValidRef) }
            val pins = o.optJSONArray("pins").lenientList(MAX_PINS) { (it as? JSONObject)?.let(MapPin::fromJson) }
            if (routes.isEmpty() && pins.isEmpty()) return null
            val camera = (o.opt("camera") as? JSONObject)?.let(MapCamera::fromJson)
            val style = (o.opt("style") as? String)?.takeIf { it in STYLES } ?: "standard"
            return MapBlock(routes, pins, camera, style)
        }

        /**
         * Builds a pins-only block that satisfies the parser's limits: caps pin count and text length,
         * and if the body is over [MAX_BYTES] drops subtitles first, then trailing pins. Null if no pins remain.
         */
        fun fitting(pins: List<MapPin>): MapBlock? {
            var kept = pins.take(MAX_PINS).map {
                it.copy(title = it.title.take(MAX_TITLE), subtitle = it.subtitle?.take(MAX_TITLE)?.takeIf { s -> s.isNotEmpty() })
            }
            if (kept.isEmpty()) return null
            fun block(p: List<MapPin>) = MapBlock(emptyList(), p, null, "standard")
            fun fits(p: List<MapPin>) = block(p).body().toByteArray(Charsets.UTF_8).size <= MAX_BYTES
            if (!fits(kept)) kept = kept.map { it.copy(subtitle = null) }
            while (kept.isNotEmpty() && !fits(kept)) kept = kept.dropLast(1)
            return kept.takeIf { it.isNotEmpty() }?.let(::block)
        }
    }
}
