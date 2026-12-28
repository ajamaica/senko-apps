package com.usesenko.app.ui.sessions

import com.usesenko.app.ui.sessions.BootAnimation.Launch
import com.usesenko.app.ui.sessions.BootAnimation.Piece
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class BootAnimationTest {
    @Test
    fun `plays on a cold launch to Home`() {
        assertTrue(BootAnimation.shouldPlay(Launch()))
    }

    @Test
    fun `never plays otherwise`() {
        listOf(
            Launch(coldStart = false), Launch(landsOnHome = false), Launch(showsOnboarding = true),
            Launch(locked = true), Launch(reduceMotion = true), Launch(underTest = true),
        ).forEach { assertFalse(it.toString(), BootAnimation.shouldPlay(it)) }
    }

    @Test
    fun `timings match the design`() {
        assertEquals(120, BootAnimation.HOLD_MS)
        assertEquals(480, BootAnimation.DOCK_MS)
        assertEquals(280 to 320, BootAnimation.startMs(Piece.RequestEntry) to BootAnimation.durationMs(Piece.RequestEntry))
        assertEquals(450 to 220, BootAnimation.startMs(Piece.Header) to BootAnimation.durationMs(Piece.Header))
        assertEquals(500 to 320, BootAnimation.startMs(Piece.Tiles) to BootAnimation.durationMs(Piece.Tiles))
        assertEquals(650 to 320, BootAnimation.startMs(Piece.Rest) to BootAnimation.durationMs(Piece.Rest))
        assertEquals(45, BootAnimation.TILE_STAGGER_MS)
        assertEquals(8, BootAnimation.RISE_DP)
        assertEquals(1045, BootAnimation.TOTAL_MS)
    }

    @Test
    fun `pieces wait for their turn`() {
        assertEquals(0f, BootAnimation.progress(Piece.Header, timeMs = 440), 0f)
        assertEquals(1f, BootAnimation.progress(Piece.Rest, timeMs = 970), 0.001f)
        assertEquals(0f, BootAnimation.progress(Piece.Tiles, index = 5, timeMs = 720), 0f)
        assertEquals(1f, BootAnimation.progress(Piece.Tiles, index = 5, timeMs = 1045), 0.001f)
        val middle = BootAnimation.progress(Piece.RequestEntry, timeMs = 440)
        assertTrue(middle > 0.5f && middle < 1f) // eased out: most of the way by the halfway point
    }

    @Test
    fun `the mark holds then docks`() {
        assertEquals(0f, BootAnimation.dockProgress(120), 0f)
        assertEquals(1f, BootAnimation.dockProgress(600), 0.001f)
    }

    @Test
    fun `the flight ends with the mark over the header mark`() {
        assertEquals(240f, BootAnimation.flightSide(240f, 32f, 0f), 0f)
        assertEquals(54f, BootAnimation.flightSide(240f, 32f, 1f), 0.001f) // 32 × 108 / 64
        assertEquals(195f, BootAnimation.flightCentre(195f, 36f, 0f), 0f)
        assertEquals(36f, BootAnimation.flightCentre(195f, 36f, 1f), 0f)
    }
}
