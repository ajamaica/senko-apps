package com.usesenko.app.maps

import com.usesenko.app.sandbox.offload.MapsCommand
import com.usesenko.app.sandbox.offload.SubscriptionCache
import org.junit.Assert.*
import org.junit.Test

class MapsHandlerHelpersTest {
    @Test fun failureCachedFalseFor60sThenRetries() {
        var now = 0L
        var calls = 0
        val c = SubscriptionCache(clock = { now }, load = { calls++; throw RuntimeException("offline") })
        assertFalse(c.get()); assertEquals(1, calls)
        now = 59_000; assertFalse(c.get()); assertEquals(1, calls)
        now = 60_001; assertFalse(c.get()); assertEquals(2, calls)
    }

    @Test fun successCachedFor5Minutes() {
        var now = 0L
        var calls = 0
        val c = SubscriptionCache(clock = { now }, load = { calls++; true })
        assertTrue(c.get()); now = 299_000
        assertTrue(c.get()); assertEquals(1, calls)
        now = 300_001
        assertTrue(c.get()); assertEquals(2, calls)
    }

    @Test fun classifiesLocationOutcomes() {
        assertTrue(MapsCommand.classifyLocation(77, "") is MapsCommand.Loc.Denied)
        assertTrue(MapsCommand.classifyLocation(126, "") is MapsCommand.Loc.Denied)
        assertTrue(MapsCommand.classifyLocation(1, "{}") is MapsCommand.Loc.Unavailable)
        assertTrue(MapsCommand.classifyLocation(0, "garbage") is MapsCommand.Loc.Unavailable)
        val f = MapsCommand.classifyLocation(0, """{"latitude":19.4,"longitude":-99.1}""") as MapsCommand.Loc.Found
        assertEquals(19.4, f.at.lat, 0.0001)
    }

    @Test fun searchOutputReportsLocationUsed() {
        assertFalse(MapsCommand.searchOutput("x", emptyList(), locationUsed = false).getBoolean("location_used"))
        assertTrue(MapsCommand.searchOutput("x", emptyList()).getBoolean("location_used"))
    }
}
