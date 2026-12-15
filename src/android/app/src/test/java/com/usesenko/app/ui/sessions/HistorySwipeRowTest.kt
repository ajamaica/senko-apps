package com.usesenko.app.ui.sessions

import org.junit.Assert.assertEquals
import org.junit.Test

class HistorySwipeRowTest {
    private val width = 76f
    private fun rest(offset: Float, velocity: Float = 0f) = historyRestingOffset(offset, velocity, width, flickVelocity = 125f)

    @Test
    fun `a slow release goes by half an action`() {
        assertEquals(0f, rest(38f))
        assertEquals(width, rest(39f))
        assertEquals(0f, rest(-38f))
        assertEquals(-width * 2, rest(-39f))
        assertEquals(-width * 2, rest(-150f))
    }

    @Test
    fun `a flick opens the side being uncovered`() {
        assertEquals(width, rest(10f, velocity = 400f))
        assertEquals(-width * 2, rest(-10f, velocity = -400f))
    }

    @Test
    fun `a flick back closes an open row`() {
        assertEquals(0f, rest(70f, velocity = -400f))
        assertEquals(0f, rest(-140f, velocity = 400f))
    }

    @Test
    fun `a slow drift is not a flick`() {
        assertEquals(0f, rest(10f, velocity = 100f))
        assertEquals(width, rest(60f, velocity = -100f))
    }
}
