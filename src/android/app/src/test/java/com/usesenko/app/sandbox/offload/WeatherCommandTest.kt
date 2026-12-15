package com.usesenko.app.sandbox.offload

import com.usesenko.app.maps.LatLon
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class WeatherCommandTest {
    private fun args(vararg a: String) = OffloadArgs(a.toList(), booleanFlags = setOf("block"))

    @Test fun explicitCoordinatesSkipTheDevice() {
        var asked = false
        val r = WeatherCommand.resolveCoordinates(args("report", "--lat", "19.4", "--lng=-99.1"), "report") { asked = true; MapsCommand.Loc.Unavailable }
        assertEquals(WeatherCommand.Coords.Ok(19.4, -99.1, fromDevice = false), r)
        assertFalse(asked)
    }

    @Test fun outOfRangeCoordinatesExit2() {
        val r = WeatherCommand.resolveCoordinates(args("report", "--lat", "91", "--lon", "0"), "report") { MapsCommand.Loc.Unavailable }
        assertEquals(2, (r as WeatherCommand.Coords.Error).exitCode)
    }

    @Test fun onlyOneCoordinateExit2() {
        val r = WeatherCommand.resolveCoordinates(args("report", "--lat", "19"), "report") { MapsCommand.Loc.Unavailable }
        assertEquals(2, (r as WeatherCommand.Coords.Error).exitCode)
        val bad = WeatherCommand.resolveCoordinates(args("report", "--lat", "x", "--lon", "1"), "report") { MapsCommand.Loc.Unavailable }
        assertEquals(2, (bad as WeatherCommand.Coords.Error).exitCode)
    }

    @Test fun noCoordinatesUseDeviceLocation() {
        val r = WeatherCommand.resolveCoordinates(args("report", "--block"), "report") { MapsCommand.Loc.Found(LatLon(19.43, -99.13)) }
        assertEquals(WeatherCommand.Coords.Ok(19.43, -99.13, fromDevice = true), r)
    }

    @Test fun deviceLocationFailures() {
        val denied = WeatherCommand.resolveCoordinates(args("current"), "current") { MapsCommand.Loc.Denied } as WeatherCommand.Coords.Error
        assertEquals(1, denied.exitCode)
        assertEquals("location_denied", JSONObject(denied.body).getString("error"))
        val none = WeatherCommand.resolveCoordinates(args("current"), "current") { MapsCommand.Loc.Unavailable } as WeatherCommand.Coords.Error
        assertEquals("location_unavailable", JSONObject(none.body).getString("error"))
    }

    @Test fun negativeValueWithoutEqualsParses() {
        val r = WeatherCommand.resolveCoordinates(args("report", "--lat", "19.4", "--lon", "-99.1"), "report") { MapsCommand.Loc.Found(LatLon(0.0, 0.0)) }
        assertEquals(WeatherCommand.Coords.Ok(19.4, -99.1, fromDevice = false), r)
    }

    @Test fun valuelessCoordinateFlagIsAnError() {
        val r = WeatherCommand.resolveCoordinates(args("report", "--lat", "--lon", "1"), "report") { MapsCommand.Loc.Found(LatLon(0.0, 0.0)) }
        assertEquals(2, (r as WeatherCommand.Coords.Error).exitCode)
    }

    @Test fun blockFlagDoesNotSwallowTheSubcommand() {
        val a = args("--block", "report")
        assertTrue(a.hasFlag("block"))
        assertEquals(listOf("report"), a.positional)
    }

    @Test fun blockNamePrefersLabel() {
        var geocoded = false
        assertEquals("Home", WeatherCommand.blockName("  Home ") { geocoded = true; "Coyoacán" })
        assertFalse(geocoded)
        assertEquals("Coyoacán", WeatherCommand.blockName("  ") { "Coyoacán" })
        assertNull(WeatherCommand.blockName(null) { null })
    }
}
