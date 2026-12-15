package com.usesenko.app.ui.theme

import androidx.compose.animation.core.SnapSpec
import androidx.compose.animation.core.TweenSpec
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class SenkoMotionTest {
    @Test
    fun `the four durations are the approved ones`() {
        assertEquals(listOf(120, 220, 320, 480), listOf(SenkoMotion.QUICK, SenkoMotion.STANDARD, SenkoMotion.EMPHASIZED, SenkoMotion.ENTRANCE))
    }

    @Test
    fun `a token tween uses the one ease-out curve`() {
        val spec = SenkoMotion.tween<Float>(SenkoMotion.EMPHASIZED, delayMillis = 40) as TweenSpec<Float>
        assertEquals(320, spec.durationMillis)
        assertEquals(40, spec.delay)
        assertSame(SenkoMotion.Ease, spec.easing)
    }

    @Test
    fun `the curve only eases out and never overshoots`() {
        var last = 0f
        for (step in 1..100) {
            val value = SenkoMotion.Ease.transform(step / 100f)
            assertTrue("no bounce at $step: $value after $last", value >= last && value <= 1.0001f)
            last = value
        }
        assertTrue(SenkoMotion.Ease.transform(0.25f) > 0.25f)
    }

    @Test
    fun `reduced motion snaps and full motion tweens`() {
        assertTrue(SenkoMotion.spec<Float>(SenkoMotion.STANDARD, reduceMotion = true) is SnapSpec<Float>)
        val moving = SenkoMotion.spec<Float>(SenkoMotion.STANDARD, reduceMotion = false) as TweenSpec<Float>
        assertEquals(220, moving.durationMillis)
        assertSame(SenkoMotion.Ease, moving.easing)
    }
}
