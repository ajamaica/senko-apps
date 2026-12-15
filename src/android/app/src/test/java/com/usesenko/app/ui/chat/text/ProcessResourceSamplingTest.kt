package com.usesenko.app.ui.chat.text

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.util.Locale

class ProcessResourceSamplingTest {
    private val tail = "S 1 2 3 4 5 6 7 8 9 10 300 40 5000 6000 20 0 12 0 99"

    @Test fun `ticks are user plus kernel without children`() {
        assertEquals(340L, ProcessStatLine.cpuTicks("123 (app) $tail\n"))
    }

    @Test fun `a name holding spaces and a closing bracket does not shift the fields`() {
        assertEquals(340L, ProcessStatLine.cpuTicks("123 (a) b (c) d) $tail"))
    }

    @Test fun `a truncated or malformed line gives no sample`() {
        assertNull(ProcessStatLine.cpuTicks("123 (app) S 1 2 3 4 5 6 7 8 9 10 300"))
        assertNull(ProcessStatLine.cpuTicks("123 app S 1 2 3"))
        assertNull(ProcessStatLine.cpuTicks(""))
        assertNull(ProcessStatLine.cpuTicks("123 (app) S 1 2 3 4 5 6 7 8 9 10 x 40"))
        assertNull(ProcessStatLine.cpuTicks("123 (app) S 1 2 3 4 5 6 7 8 9 10 -1 40"))
    }

    @Test fun `an empty window reads zero`() {
        assertEquals(0.0, CpuWindow().percent(100), 0.0)
    }

    @Test fun `the window is summed ticks over summed time, not a mean of means`() {
        val window = CpuWindow()
        window.add(ticks = 100, nanos = 1_000_000_000) // 100% for 1 s
        window.add(ticks = 0, nanos = 3_000_000_000) // 0% for 3 s
        assertEquals(25.0, window.percent(100), 1e-9)
    }

    @Test fun `use may exceed one core`() {
        val window = CpuWindow()
        window.add(ticks = 220, nanos = 2_000_000_000)
        assertEquals(110.0, window.percent(100), 1e-9)
    }

    @Test fun `only the last five deltas count`() {
        val window = CpuWindow()
        window.add(ticks = 1_000, nanos = 1_000_000_000)
        repeat(5) { window.add(ticks = 50, nanos = 1_000_000_000) }
        assertEquals(50.0, window.percent(100), 1e-9)
    }

    @Test fun `negative ticks and non-positive wall time are dropped`() {
        val window = CpuWindow()
        window.add(ticks = 50, nanos = 1_000_000_000)
        window.add(ticks = -10, nanos = 1_000_000_000)
        window.add(ticks = 500, nanos = 0)
        window.add(ticks = 500, nanos = -1)
        assertEquals(50.0, window.percent(100), 1e-9)
    }

    @Test fun `clear forgets the history`() {
        val window = CpuWindow()
        window.add(ticks = 50, nanos = 1_000_000_000)
        window.clear()
        assertEquals(0.0, window.percent(100), 0.0)
    }

    @Test fun `labels keep the shapes the ribbon shows`() {
        val gib = 1024L * 1024 * 1024
        val reading = ResourceReading(110.4, gib + gib / 5, 8 * gib)
        assertEquals("CPU 110%", reading.cpuLabel(Locale.US))
        assertEquals("MEM 1.2/8.0 GB", reading.memoryLabel(compact = false, locale = Locale.US))
        assertEquals("MEM 1.2G", reading.memoryLabel(compact = true, locale = Locale.US))
    }

    @Test fun `the CPU label is floored at zero`() {
        assertEquals("CPU 0%", ResourceReading(cpuPercent = -3.0).cpuLabel(Locale.US))
    }
}
