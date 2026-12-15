package com.usesenko.app.maps

import org.json.JSONArray
import org.junit.Assert.assertEquals
import org.junit.Test
import java.io.File

internal fun fixture(name: String): String =
    File("../../shared/maps/fixtures/$name").takeIf { it.exists() }?.readText()
        ?: File("../../../shared/maps/fixtures/$name").readText()

class Polyline6Test {
    @Test fun sharedVectors() {
        val vectors = JSONArray(fixture("polyline6_vectors.json"))
        for (i in 0 until vectors.length()) {
            val v = vectors.getJSONObject(i)
            val pts = v.getJSONArray("points").let { a ->
                (0 until a.length()).map { LatLon(a.getJSONArray(it).getDouble(0), a.getJSONArray(it).getDouble(1)) }
            }
            assertEquals(v.getString("encoded"), Polyline6.encode(pts))
            val decoded = Polyline6.decode(v.getString("encoded"))
            assertEquals(pts.size, decoded.size)
            pts.zip(decoded).forEach { (a, b) ->
                assertEquals(a.lat, b.lat, 1e-6); assertEquals(a.lon, b.lon, 1e-6)
            }
        }
    }

    @Test fun decodesLongPolyline() {
        val pts = (0 until 20_000).map { LatLon(19 + it * 1e-5, -99 - it * 1e-5) }
        assertEquals(20_000, Polyline6.decode(Polyline6.encode(pts)).size)
    }

    @Test fun truncatedInputStopsCleanly() {
        assertEquals(1, Polyline6.decode("ohaad@~ora|DoaD").size)
    }

    @Test fun hugeVarintStopsWithoutOverflow() {
        // One valid point, then a varint with far more continuation bytes than any 64-bit value needs.
        val s = Polyline6.encode(listOf(LatLon(19.0, -99.0))) + "~".repeat(40) + "?"
        val decoded = Polyline6.decode(s)
        assertEquals(1, decoded.size)
        assertEquals(19.0, decoded[0].lat, 1e-6)
    }

    @Test fun outOfRangePointsAreDropped() {
        // encode() does not validate, so it can craft hostile input: lat 95 and lon 200 must be dropped.
        val s = Polyline6.encode(listOf(LatLon(19.0, -99.0), LatLon(95.0, -99.0), LatLon(19.0, 200.0), LatLon(19.5, -99.5)))
        assertEquals(listOf(LatLon(19.0, -99.0), LatLon(19.5, -99.5)), Polyline6.decode(s))
    }
}
