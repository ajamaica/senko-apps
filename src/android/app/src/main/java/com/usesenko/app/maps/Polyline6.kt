package com.usesenko.app.maps

import kotlin.math.roundToLong

data class LatLon(val lat: Double, val lon: Double)

/** Encoded polyline, precision 6. Contract: src/shared/maps/README.md. */
object Polyline6 {
    private const val FACTOR = 1e6

    fun encode(points: List<LatLon>): String {
        val sb = StringBuilder(points.size * 8)
        var pLat = 0L; var pLon = 0L
        for (p in points) {
            val lat = (p.lat * FACTOR).roundToLong(); val lon = (p.lon * FACTOR).roundToLong()
            append(lat - pLat, sb); append(lon - pLon, sb)
            pLat = lat; pLon = lon
        }
        return sb.toString()
    }

    private fun append(delta: Long, sb: StringBuilder) {
        var v = if (delta < 0) (delta shl 1).inv() else delta shl 1
        while (v >= 0x20) { sb.append(((0x20 or (v and 0x1f).toInt()) + 63).toChar()); v = v shr 5 }
        sb.append((v + 63).toInt().toChar())
    }

    /** Longest varint accepted (11 x 5 = 55 bits); longer input is hostile/corrupt and ends decoding. */
    private const val MAX_VARINT_CHARS = 11

    /**
     * Decodes [s], stopping at truncated or over-long varints and dropping points outside
     * lat [-90, 90] / lon [-180, 180], so hostile input can never reach map APIs that throw.
     */
    fun decode(s: String): List<LatLon> {
        val out = ArrayList<LatLon>(s.length / 4)
        var i = 0; var lat = 0L; var lon = 0L
        fun next(): Long? {
            var result = 0L; var shift = 0
            while (i < s.length && shift < MAX_VARINT_CHARS * 5) {
                val b = s[i++].code - 63
                result = result or ((b and 0x1f).toLong() shl shift)
                shift += 5
                if (b < 0x20) return if (result and 1L != 0L) (result shr 1).inv() else result shr 1
            }
            return null
        }
        while (i < s.length) {
            val dLat = next() ?: break
            val dLon = next() ?: break
            lat += dLat; lon += dLon
            val p = LatLon(lat / FACTOR, lon / FACTOR)
            if (p.lat in -90.0..90.0 && p.lon in -180.0..180.0) out.add(p)
        }
        return out
    }
}
