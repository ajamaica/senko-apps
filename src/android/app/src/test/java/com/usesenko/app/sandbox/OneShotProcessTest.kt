package com.usesenko.app.sandbox

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Runs real host `sh` processes: the timeout must hold even when a read would block. */
class OneShotProcessTest {
    private fun sh(script: String) = ProcessBuilder("sh", "-c", script).redirectErrorStream(true)

    @Test fun returnsOutputAndExitCode() {
        val r = OneShotProcess.run(sh("echo hi; exit 3"), timeoutMs = 10_000, killTree = { it.destroyForcibly() })
        assertEquals(3, r.exitCode)
        assertEquals("hi\n", r.output)
        assertFalse(r.timedOut)
    }

    @Test fun stdinIsClosedSoAReadDoesNotHang() {
        val start = System.currentTimeMillis()
        val r = OneShotProcess.run(sh("cat; echo done"), timeoutMs = 10_000, killTree = { it.destroyForcibly() })
        assertEquals("done\n", r.output)
        assertTrue(System.currentTimeMillis() - start < 5_000)
    }

    @Test fun aHungCommandIsKilledAtTheTimeout() {
        var killed = 0
        val start = System.currentTimeMillis()
        val r = OneShotProcess.run(sh("echo started; sleep 120"), timeoutMs = 500, killTree = { killed++; it.destroyForcibly() })
        val took = System.currentTimeMillis() - start
        assertTrue(r.timedOut)
        assertEquals(124, r.exitCode)
        assertTrue(r.output.startsWith("started"))
        assertTrue("took $took ms", took < 5_000)
        assertTrue(killed >= 1)
    }

    @Test fun aBackgroundChildHoldingStdoutDoesNotBlockTheResult() {
        // The child outlives sh and keeps the pipe open; the read must not block past the timeout.
        val start = System.currentTimeMillis()
        val r = OneShotProcess.run(sh("sleep 120 & echo bg"), timeoutMs = 500, killTree = { it.destroyForcibly() })
        val took = System.currentTimeMillis() - start
        assertTrue("took $took ms", took < 6_000)
        assertTrue(r.output.startsWith("bg"))
    }
}
