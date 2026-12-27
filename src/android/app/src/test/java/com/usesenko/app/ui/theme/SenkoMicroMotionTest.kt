package com.usesenko.app.ui.theme

import androidx.compose.animation.core.SnapSpec
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** The values behind the micro-animation patterns, one section per pattern. */
class SenkoMicroMotionTest {
    // Press

    @Test
    fun pressAtRestIsUntouched() {
        for (dims in listOf(true, false)) {
            for (reduceMotion in listOf(true, false)) {
                assertEquals(
                    "dims $dims, reduceMotion $reduceMotion",
                    SenkoPressValues(scale = 1f, alpha = 1f),
                    SenkoMotion.press(pressed = false, dims = dims, reduceMotion = reduceMotion),
                )
            }
        }
    }

    @Test
    fun pressShrinksAndDims() {
        assertEquals(
            SenkoPressValues(scale = 0.975f, alpha = 0.85f),
            SenkoMotion.press(pressed = true, dims = true, reduceMotion = false),
        )
    }

    @Test
    fun pressWithoutDimmingOnlyShrinks() {
        assertEquals(
            SenkoPressValues(scale = 0.975f, alpha = 1f),
            SenkoMotion.press(pressed = true, dims = false, reduceMotion = false),
        )
    }

    @Test
    fun pressUnderReduceMotionKeepsOnlyTheDimming() {
        assertEquals(
            SenkoPressValues(scale = 1f, alpha = 0.85f),
            SenkoMotion.press(pressed = true, dims = true, reduceMotion = true),
        )
        assertEquals(
            SenkoPressValues(scale = 1f, alpha = 1f),
            SenkoMotion.press(pressed = true, dims = false, reduceMotion = true),
        )
    }

    @Test
    fun quickSpecSnapsUnderReduceMotion() {
        assertTrue(SenkoMotion.spec<Float>(SenkoMotion.QUICK, reduceMotion = true) is SnapSpec<Float>)
    }
}
