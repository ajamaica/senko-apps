package com.usesenko.app.maps

import okhttp3.OkHttpClient
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test

class MapsServiceTest {
    private lateinit var server: MockWebServer
    private val valhalla = """{"trip":{"summary":{"length":1.699,"time":434.598},"legs":[{"shape":"ohaad@~ora|DoaD~rN",
        "maneuvers":[{"instruction":"Walk west on the walkway.","length":0.073},{"instruction":"","length":0}]}]},
        "alternates":[{"trip":{"summary":{"length":2.0,"time":500},"legs":[{"shape":"abc","maneuvers":[]}]}}]}"""
    private val nominatim = """[{"lat":"19.4326","lon":"-99.1332","type":"square","name":"Zócalo","display_name":"Zócalo, Centro, CDMX"}]"""

    @Before fun up() { server = MockWebServer().apply { start() } }
    @After fun down() { server.shutdown() }

    private fun direct() = DirectMapsBackend(OkHttpClient(), server.url("/").toString().trimEnd('/'),
        server.url("/").toString().trimEnd('/'), NominatimThrottle(0))

    @Test fun directRouteNormalizesValhalla() {
        server.enqueue(MockResponse().setBody(valhalla))
        val r = direct().route(LatLon(19.4326, -99.1332), LatLon(19.4352, -99.1412), "walking", 1)
        assertEquals(2, r.routes.size)
        assertEquals(RouteOption(1699, 435, "ohaad@~ora|DoaD~rN", listOf(RouteStep("Walk west on the walkway.", 73))), r.routes[0])
        val req = server.takeRequest()
        assertEquals("/route", req.path)
        assertEquals("pedestrian", JSONObject(req.body.readUtf8()).getString("costing"))
        assertTrue(req.getHeader("User-Agent")!!.startsWith("SenkoMaps/"))
    }

    @Test fun transitIsUnsupportedOnAndroid() {
        val e = assertThrows(MapsException::class.java) { direct().route(LatLon(0.0, 0.0), LatLon(1.0, 1.0), "transit", 0) }
        assertEquals("unsupported_mode", e.code)
        assertTrue(e.message!!.contains("Google Maps"))
    }

    @Test fun directSearchNormalizesNominatim() {
        server.enqueue(MockResponse().setBody(nominatim))
        val r = direct().search("zocalo", LatLon(19.43, -99.13), 3)
        assertEquals(PlaceResult("Zócalo", "Centro, CDMX", 19.4326, -99.1332, "square"), r.single())
        val url = server.takeRequest().requestUrl!!
        assertEquals("jsonv2", url.queryParameter("format")); assertEquals("3", url.queryParameter("limit"))
        assertNotNull(url.queryParameter("viewbox"))
        assertEquals("1", url.queryParameter("bounded"))
        assertEquals(1, server.requestCount)
    }

    @Test fun boundedSearchFallsBackToUnboundedWhenEmpty() {
        server.enqueue(MockResponse().setBody("[]"))
        server.enqueue(MockResponse().setBody(nominatim))
        var acquired = 0
        val throttle = NominatimThrottle(1000, { 0L }, { acquired++ })
        val backend = DirectMapsBackend(OkHttpClient(), server.url("/").toString().trimEnd('/'), server.url("/").toString().trimEnd('/'), throttle)
        val r = backend.search("zocalo", LatLon(19.43, -99.13), 3)
        assertEquals("Zócalo", r.single().name)
        val first = server.takeRequest().requestUrl!!
        val second = server.takeRequest().requestUrl!!
        assertEquals("1", first.queryParameter("bounded"))
        assertNotNull(second.queryParameter("viewbox"))
        assertNull(second.queryParameter("bounded"))
        // The retry waits for the throttle too.
        assertEquals(1, acquired)
    }

    @Test fun searchWithoutCenterIsUnbounded() {
        server.enqueue(MockResponse().setBody("[]"))
        assertTrue(direct().search("zocalo", null, 3).isEmpty())
        val url = server.takeRequest().requestUrl!!
        assertNull(url.queryParameter("bounded")); assertNull(url.queryParameter("viewbox"))
        assertEquals(1, server.requestCount)
    }

    @Test fun serviceRejectsTransitBeforeGeocoding() {
        var calls = 0
        val proxy = object : MapsBackend {
            override fun route(from: LatLon, to: LatLon, mode: String, alternatives: Int): RouteResult { calls++; error("unused") }
            override fun search(query: String, near: LatLon?, limit: Int): List<PlaceResult> { calls++; error("unused") }
        }
        val e = assertThrows(MapsException::class.java) { MapsService(proxy).route("Zócalo, CDMX", "Bellas Artes", "transit", 0) }
        assertEquals("unsupported_mode", e.code)
        assertTrue(e.message!!.contains("https://www.google.com/maps/dir/?api=1&origin=Z%C3%B3calo%2C+CDMX&destination=Bellas+Artes&travelmode=transit"))
        val coords = assertThrows(MapsException::class.java) { MapsService(proxy).route("19.4326,-99.1332", " 19.4352 , -99.1412 ", "transit", 0) }
        assertTrue(coords.message!!.contains("origin=19.4326,-99.1332&destination=19.4352,-99.1412&travelmode=transit"))
        val bogus = assertThrows(MapsException::class.java) { MapsService(proxy).route("a", "b", "flying", 0) }
        assertEquals("unsupported_mode", bogus.code)
        assertEquals(0, calls)
    }

    @Test fun upstreamErrorIsTyped() {
        server.enqueue(MockResponse().setResponseCode(500))
        val e = assertThrows(MapsException::class.java) { direct().route(LatLon(0.0, 0.0), LatLon(1.0, 1.0), "driving", 0) }
        assertEquals("upstream_error", e.code)
    }

    @Test fun geocodesAddressesBeforeRouting() {
        server.enqueue(MockResponse().setBody(nominatim))
        server.enqueue(MockResponse().setBody(valhalla))
        val r = MapsService(direct()).route("Zócalo, CDMX", "19.4352,-99.1412", "walking", 0)
        assertEquals("Zócalo", r.from.title)
        assertEquals("/search", server.takeRequest().requestUrl!!.encodedPath)
        server.enqueue(MockResponse().setBody("[]"))
        val e = assertThrows(MapsException::class.java) { MapsService(direct()).route("nowhere", "1,1", "walking", 0) }
        assertEquals("Could not resolve --from location", e.message)
    }

    @Test fun throttleSpacesCalls() {
        var now = 0L; val slept = mutableListOf<Long>()
        val t = NominatimThrottle(1000, { now }, { slept += it; now += it })
        t.acquire(); t.acquire(); now += 1500; t.acquire()
        assertEquals(listOf(1000L), slept)
    }

    @Test fun malformedValhallaTripIsUpstreamError() {
        server.enqueue(MockResponse().setBody("""{"trip":{"legs":[]}}"""))
        val e = assertThrows(MapsException::class.java) { direct().route(LatLon(0.0, 0.0), LatLon(1.0, 1.0), "driving", 0) }
        assertEquals("upstream_error", e.code)
    }

    @Test fun senkoBackendNormalizesMalformedBody() {
        val e = assertThrows(MapsException::class.java) { SenkoMapsBackend { "{}" }.search("q", null, 1) }
        assertEquals("upstream_error", e.code)
    }
}
