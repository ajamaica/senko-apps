package com.usesenko.app.maps

import com.usesenko.app.managed.SenkoApiException
import org.junit.Assert.assertEquals
import org.junit.Test
import java.io.IOException

class MapsProviderSelectorTest {
    private class Fake(val name: String, val fail: Exception? = null) : MapsBackend {
        var calls = 0
        override fun route(from: LatLon, to: LatLon, mode: String, alternatives: Int): RouteResult {
            calls++; fail?.let { throw it }
            return RouteResult(mode, MapPin(0.0, 0.0, name), MapPin(0.0, 0.0, name), emptyList())
        }
        override fun search(query: String, near: LatLon?, limit: Int): List<PlaceResult> {
            calls++; fail?.let { throw it }; return listOf(PlaceResult(name, "", 0.0, 0.0, ""))
        }
    }

    private fun route(s: MapsBackend) = s.route(LatLon(0.0, 0.0), LatLon(1.0, 1.0), "walking", 0).from.title

    @Test fun subscribedUsesProxy() {
        val proxy = Fake("proxy"); val direct = Fake("direct")
        assertEquals("proxy", route(MapsProviderSelector({ true }, proxy, direct)))
        assertEquals(0, direct.calls)
    }

    @Test fun notSubscribedUsesDirect() {
        val proxy = Fake("proxy"); val direct = Fake("direct")
        assertEquals("direct", route(MapsProviderSelector({ false }, proxy, direct)))
        assertEquals(0, proxy.calls)
    }

    @Test fun subscriptionCheckFailureUsesDirect() {
        assertEquals("direct", route(MapsProviderSelector({ throw IOException("offline") }, Fake("proxy"), Fake("direct"))))
    }

    @Test fun proxyDownFallsBackToDirect() {
        for (e in listOf(IOException("down"), SenkoApiException(402, "subscription_required"), SenkoApiException(503, "x"), SenkoApiException(401, "sign_in_required"))) {
            assertEquals("direct", route(MapsProviderSelector({ true }, Fake("proxy", e), Fake("direct"))))
        }
    }

    @Test fun proxyBadRequestIsNotRetriedDirect() {
        val direct = Fake("direct")
        val sel = MapsProviderSelector({ true }, Fake("proxy", SenkoApiException(400, "invalid_point")), direct)
        val e = runCatching { route(sel) }.exceptionOrNull()
        assertEquals(400, (e as SenkoApiException).status)
        assertEquals(0, direct.calls)
    }

    @Test fun malformedProxyBodyFallsBackToDirect() {
        val proxy = SenkoMapsBackend { "<html>" }
        assertEquals("direct", route(MapsProviderSelector({ true }, proxy, Fake("direct"))))
        val places = MapsProviderSelector({ true }, proxy, Fake("direct")).search("x", null, 1)
        assertEquals("direct", places.single().name)
    }

    @Test fun proxyUpstreamMapsErrorFallsBackToDirect() {
        val e = MapsException("upstream_error", "bad")
        assertEquals("direct", route(MapsProviderSelector({ true }, Fake("proxy", e), Fake("direct"))))
    }
}
