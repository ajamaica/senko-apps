package com.usesenko.app.service

import kotlin.concurrent.thread
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** A stop never reaches a foreground service whose start has not called startForeground yet. */
class ForegroundStartGateTest {

    private val calls = mutableListOf<String>()
    private val gate = ForegroundStartGate()

    private fun start() = gate.start { calls += "start" }
    private fun stop() = gate.stop { calls += "stop" }
    private fun foregrounded() = gate.foregrounded { calls += "held stop" }

    @Test
    fun `stop with nothing pending is immediate`() {
        assertTrue(stop())
        assertEquals(listOf("stop"), calls)
    }

    @Test
    fun `stop during a start is held and applied by that start`() {
        start()
        assertFalse(stop())
        assertTrue(foregrounded())
        assertEquals(listOf("start", "held stop"), calls)
    }

    @Test
    fun `held stop waits for the last pending start`() {
        start()
        start()
        assertFalse(stop())
        assertFalse(foregrounded())
        assertTrue(foregrounded())
        assertEquals(listOf("start", "start", "held stop"), calls)
    }

    @Test
    fun `newer start cancels a held stop`() {
        start()
        assertFalse(stop())
        start()
        assertFalse(foregrounded())
        assertFalse(foregrounded())
        assertEquals(listOf("start", "start"), calls)
    }

    @Test
    fun `failed start is not waited for`() {
        runCatching { gate.start { throw IllegalStateException("not allowed") } }
        assertTrue(stop())
    }

    @Test
    fun `start without a stop keeps running`() {
        start()
        assertFalse(foregrounded())
        assertEquals(listOf("start"), calls)
    }

    @Test
    fun `a start cannot land between a stop decision and the stop`() {
        start()
        assertFalse(stop())
        val events = java.util.Collections.synchronizedList(mutableListOf<String>())
        var newerStart: Thread? = null
        val applied = gate.foregrounded {
            // Another thread requests a start while the held stop is being applied.
            newerStart = thread { gate.start { events += "newer start" } }
            Thread.sleep(150) // time for the newer start to reach the gate
            events += "held stop"
        }
        newerStart!!.join(2_000)
        assertTrue(applied)
        // The newer start waits for the stop, then counts as pending, so the next stop is held.
        assertEquals(listOf("held stop", "newer start"), events)
        assertFalse(stop())
    }
}
