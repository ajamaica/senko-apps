package com.usesenko.app.maps

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Locale

class MapLinksTest {
    private val zocalo = MapPin(19.432608, -99.133209, "Zócalo")
    private val bellas = MapPin(19.435230, -99.141213, "Bellas Artes")
    private fun route(mode: String) = RouteFile("r_0123456789ab", mode, 1712, 410, "", zocalo, bellas, emptyList())

    @Test fun zoomForSpanIsMonotonicAndClamped() {
        assertEquals(18.0, MapLinks.zoomForSpan(10.0), 0.0)
        assertEquals(2.0, MapLinks.zoomForSpan(20_000_000.0), 0.0)
        val z = MapLinks.zoomForSpan(2000.0)
        assertTrue(z in 14.0..15.0)
        assertTrue(MapLinks.zoomForSpan(1000.0) > z)
    }

    @Test fun coordNeverUsesScientificNotationOrLocaleComma() {
        val prev = Locale.getDefault()
        try {
            Locale.setDefault(Locale.GERMANY)
            assertEquals("0.000010", MapLinks.coord(0.00001))
            assertEquals("-99.133209", MapLinks.coord(-99.133209))
        } finally { Locale.setDefault(prev) }
    }

    @Test fun googleDirectionsUseRouteEndpointsAndMode() {
        val block = MapBlock(listOf("senko://maps/r_0123456789ab.json"), emptyList(), null, "standard")
        assertEquals(
            "https://www.google.com/maps/dir/?api=1&origin=19.432608,-99.133209&destination=19.435230,-99.141213&travelmode=walking",
            MapLinks.googleMapsUrl(block, route("walking")))
        assertTrue(MapLinks.googleMapsUrl(block, route("cycling"))!!.endsWith("travelmode=bicycling"))
        assertTrue(MapLinks.googleMapsUrl(block, route("driving"))!!.endsWith("travelmode=driving"))
    }

    @Test fun googleSearchFallsBackToFirstPinOrNull() {
        val pins = MapBlock(emptyList(), listOf(bellas, zocalo), null, "standard")
        assertEquals("https://www.google.com/maps/search/?api=1&query=19.435230,-99.141213", MapLinks.googleMapsUrl(pins, null))
        val routeOnly = MapBlock(listOf("senko://maps/r_0123456789ab.json"), emptyList(), null, "standard")
        assertNull(MapLinks.googleMapsUrl(routeOnly, null))
        assertNull(MapLinks.target(routeOnly, null))
    }

    @Test fun geoUriEncodesTitle() {
        assertEquals("geo:19.435230,-99.141213?q=19.435230,-99.141213(Bellas%20Artes)", MapLinks.geoUri(bellas))
        assertEquals("geo:1.000000,2.000000?q=1.000000,2.000000", MapLinks.geoUri(MapPin(1.0, 2.0, "")))
        assertTrue(MapLinks.geoUri(MapPin(1.0, 2.0, "a)b&c")).endsWith("(a%29b%26c)"))
    }

    @Test fun summaryRoundsToMinutes() {
        val prev = Locale.getDefault()
        try {
            Locale.setDefault(Locale.US)
            assertEquals("1.7 km · 7 min · Walking", MapLinks.summary(route("walking")))
        } finally { Locale.setDefault(prev) }
    }
}
