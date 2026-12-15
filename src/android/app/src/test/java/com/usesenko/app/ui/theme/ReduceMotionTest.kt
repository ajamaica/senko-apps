package com.usesenko.app.ui.theme

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ReduceMotionTest {
    @Test
    fun `only a zero animator scale reduces motion`() {
        assertTrue(reducesMotion(0f))
        assertFalse(reducesMotion(1f))
        assertFalse(reducesMotion(0.5f))
        assertFalse(reducesMotion(10f))
    }
}
