package com.usesenko.app.maps

import com.usesenko.app.sandbox.offload.MapsCommand
import org.junit.Assert.*
import org.junit.Test

class MapsCommandTest {
    private val result = RouteResult("walking", MapPin(19.4326, -99.1332, "Zócalo"), MapPin(19.4352, -99.1412, "Bellas Artes"),
        listOf(RouteOption(1699, 435, "ohaad@~ora|DoaD~rN", listOf(RouteStep("Walk west.", 73))), RouteOption(2000, 500, "abc", emptyList())))

    @Test fun routeOutputPersistsEveryRouteAndEmitsBlock() {
        val saved = mutableListOf<RouteFile>()
        val o = MapsCommand.routeOutput(result) { saved += it; "senko://maps/${it.id}.json" }
        assertEquals(1.7, o.getDouble("distance_km"), 0.001)
        assertEquals(7.3, o.getDouble("duration_minutes"), 0.001)
        assertEquals("Walk west.", o.getJSONArray("steps").getJSONObject(0).getString("instruction"))
        assertEquals(1, o.getJSONArray("alternatives").length())
        assertEquals(2, saved.size)
        val block = requireNotNull(MapBlock.parse(o.getString("map_block").removePrefix("```map\n").removeSuffix("\n```")))
        assertEquals(saved.map { "senko://maps/${it.id}.json" }, block.routes)
        assertEquals(listOf("Zócalo", "Bellas Artes"), block.pins.map { it.title })
    }

    @Test fun routeOutputWithoutStorageOmitsBlock() {
        val o = MapsCommand.routeOutput(result) { null }
        assertEquals("", o.getString("map_block"))
        assertEquals(0, o.getJSONArray("route_refs").length())
    }

    @Test fun routeOutputTruncatesLongTitles() {
        val long = "x".repeat(200)
        val r = result.copy(from = MapPin(1.0, 2.0, long), to = MapPin(3.0, 4.0, long))
        val saved = mutableListOf<RouteFile>()
        MapsCommand.routeOutput(r) { saved += it; "senko://maps/${it.id}.json" }
        assertTrue(saved.all { it.from.title.length == MapBlock.MAX_TITLE && it.to.title.length == MapBlock.MAX_TITLE })
    }

    @Test fun searchOutputEmitsPins() {
        val o = MapsCommand.searchOutput("cafe", listOf(PlaceResult("Mixue", "Madero", 19.43, -99.13, "cafe")))
        assertEquals(1, o.getInt("count"))
        val block = requireNotNull(MapBlock.parse(o.getString("map_block").removePrefix("```map\n").removeSuffix("\n```")))
        assertEquals("Mixue", block.pins.single().title)
    }

    @Test fun searchLimitIsClampedToProxyRange() {
        assertEquals(10, MapsCommand.searchLimit(null))
        assertEquals(1, MapsCommand.searchLimit(0))
        assertEquals(1, MapsCommand.searchLimit(-5))
        assertEquals(7, MapsCommand.searchLimit(7))
        assertEquals(20, MapsCommand.searchLimit(50))
    }
}
