package com.usesenko.app.maps

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class MapBlockTest {
    @get:Rule val tmp = TemporaryFolder()

    private val ref = "senko://maps/r_0123456789ab.json"

    @Test fun parsesValidBlockAndDropsInvalidPins() {
        val b = requireNotNull(MapBlock.parse(fixture("block_valid.json")))
        assertEquals(listOf(ref), b.routes)
        assertEquals(listOf("Zócalo", "Bellas Artes"), b.pins.map { it.title })
    }

    @Test fun partialJsonIsInvalid() { assertNull(MapBlock.parse(fixture("block_partial.txt"))) }

    @Test fun rejectsForeignRouteRefs() {
        val b = requireNotNull(MapBlock.parse(fixture("block_foreign_ref.json")))
        assertTrue(b.routes.isEmpty()); assertEquals(1, b.pins.size)
    }

    @Test fun emptyBlockIsNull() { assertNull(MapBlock.parse("""{"routes":[],"pins":[]}""")) }

    @Test fun limitsAndTruncation() {
        val pins = (0 until 60).joinToString(",") { """{"lat":1,"lon":1,"title":"${"x".repeat(100)}$it"}""" }
        val b = requireNotNull(MapBlock.parse("""{"pins":[$pins]}"""))
        assertEquals(50, b.pins.size); assertEquals(80, b.pins[0].title.length)
        assertNull(MapBlock.parse(" ".repeat(16_385) + "{}"))
    }

    @Test fun fencedMarkdownRoundTrips() {
        val b = MapBlock(listOf(ref), listOf(MapPin(1.0, 2.0, "A")), null, "standard")
        val md = b.fencedMarkdown()
        assertTrue(md.startsWith("```map\n") && md.endsWith("\n```"))
        assertEquals(b, MapBlock.parse(md.removePrefix("```map\n").removeSuffix("\n```")))
    }

    @Test fun refMustMatchExactly() {
        assertTrue(MapBlock.isValidRef(ref))
        assertFalse(MapBlock.isValidRef("$ref\n"))
        assertFalse(MapBlock.isValidRef(" $ref"))
        assertFalse(MapBlock.isValidRef("senko://maps/r_0123456789AB.json"))
    }

    @Test fun malformedElementsDropOnlyThemselves() {
        val b = requireNotNull(MapBlock.parse("""{
            "routes":[123, null, {"a":1}, "$ref"],
            "pins":[{"lat":"1","lon":2,"title":"strlat"},
                    {"lat":1,"lon":2,"title":5},
                    {"lat":1,"lon":2,"title":"ok","subtitle":7},
                    "junk",
                    {"lat":3,"lon":4,"title":"good"}],
            "camera":"nope"}"""))
        assertEquals(listOf(ref), b.routes)
        assertEquals(listOf("good"), b.pins.map { it.title })
        assertNull(b.camera)
    }

    @Test fun numericRouteEntryIsNotStringified() {
        assertNull(MapBlock.parse("""{"routes":[123456789012]}"""))
    }

    @Test fun cameraValidation() {
        fun cam(c: String) = MapBlock.parse("""{"pins":[{"lat":1,"lon":1,"title":"a"}],"camera":$c}""")!!.camera
        assertEquals(MapCamera(10.0, 20.0, 2000.0), cam("""{"lat":10,"lon":20,"span_m":2000}"""))
        assertNull(cam("""{"lat":91,"lon":20,"span_m":2000}"""))
        assertNull(cam("""{"lat":10,"lon":181,"span_m":2000}"""))
        assertNull(cam("""{"lat":10,"lon":20,"span_m":0}"""))
        assertNull(cam("""{"lat":10,"lon":20,"span_m":30000000}"""))
        assertNull(cam("""{"lat":"10","lon":20,"span_m":2000}"""))
    }

    @Test fun fittingCapsAndFitsBudget() {
        val cjk = "漢".repeat(80)
        val pins = (0 until 50).map { MapPin(1.0 + it * 0.001, 2.0, cjk, cjk) }
        val b = requireNotNull(MapBlock.fitting(pins))
        val body = b.fencedMarkdown().removePrefix("```map\n").removeSuffix("\n```")
        assertTrue(body.toByteArray().size <= MapBlock.MAX_BYTES)
        assertNotNull(MapBlock.parse(body))
        assertTrue(b.pins.isNotEmpty())
    }

    @Test fun fittingNormalizesAndRejectsEmpty() {
        assertNull(MapBlock.fitting(emptyList()))
        val b = requireNotNull(MapBlock.fitting(listOf(MapPin(1.0, 2.0, "x".repeat(100), ""))))
        assertNull(b.pins[0].subtitle); assertEquals(80, b.pins[0].title.length)
        assertEquals(50, requireNotNull(MapBlock.fitting((0 until 60).map { MapPin(1.0, 2.0, "p") })).pins.size)
    }

    @Test fun routeFileFixtureAndStore() {
        val r = requireNotNull(RouteFile.fromJson(JSONObject(fixture("route_walk.json"))))
        assertEquals(73, r.steps.single().distanceM)
        val id = RouteFiles.newId()
        assertTrue(MapBlock.isValidRef("senko://maps/$id.json"))
        val written = RouteFiles.write(tmp.root, r.copy(id = id))
        assertEquals("senko://maps/$id.json", written)
        assertEquals(r.copy(id = id), RouteFiles.read(tmp.root, written))
        assertNull(RouteFiles.read(tmp.root, "senko://maps/r_ffffffffffff.json"))
        assertNull(RouteFiles.read(tmp.root, "senko://attachments/$id.json"))
    }

    @Test fun writeRefusesInvalidId() {
        val r = requireNotNull(RouteFile.fromJson(JSONObject(fixture("route_walk.json"))))
        for (bad in listOf("../evil", "r_short", "x/../../y", "")) {
            assertThrows(IllegalArgumentException::class.java) { RouteFiles.write(tmp.root, r.copy(id = bad)) }
        }
    }

    @Test fun hostDirIsStableAppPrivateDirAndRoundTrips() {
        val filesDir = tmp.newFolder("files")
        val dir = RouteFiles.hostDir(filesDir)
        // Pure function of filesDir (no runtime/rootfs dependency), outside the sandbox-bound senko-global pool.
        assertEquals(java.io.File(filesDir, "chat-maps"), dir)
        assertEquals(dir, RouteFiles.hostDir(filesDir))
        val r = requireNotNull(RouteFile.fromJson(JSONObject(fixture("route_walk.json")))).copy(id = RouteFiles.newId())
        val ref = RouteFiles.write(dir, r)
        assertTrue(java.io.File(dir, "${r.id}.json").isFile)
        assertEquals(r, RouteFiles.read(RouteFiles.hostDir(filesDir), ref))
    }
}
