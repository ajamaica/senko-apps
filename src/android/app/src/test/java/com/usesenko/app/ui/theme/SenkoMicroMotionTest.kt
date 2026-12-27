package com.usesenko.app.ui.theme

import androidx.compose.animation.core.SnapSpec
import com.usesenko.app.ui.components.SenkoGlyphLayer
import com.usesenko.app.ui.components.SenkoGlyphSwapStyle
import com.usesenko.app.ui.components.layers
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

    // Glyph swap

    private val shown = SenkoGlyphLayer(alpha = 1f, scale = 1f, degrees = 0f)

    @Test
    fun toggleOff() {
        assertEquals(
            shown to SenkoGlyphLayer(alpha = 0f, scale = 0.6f, degrees = 0f),
            SenkoGlyphSwapStyle.Toggle.layers(on = false, reduceMotion = false),
        )
    }

    @Test
    fun toggleOn() {
        assertEquals(
            SenkoGlyphLayer(alpha = 0f, scale = 1f, degrees = 0f) to shown,
            SenkoGlyphSwapStyle.Toggle.layers(on = true, reduceMotion = false),
        )
    }

    @Test
    fun replaceOff() {
        assertEquals(
            shown to SenkoGlyphLayer(alpha = 0f, scale = 0.5f, degrees = 0f),
            SenkoGlyphSwapStyle.Replace.layers(on = false, reduceMotion = false),
        )
    }

    @Test
    fun replaceOn() {
        assertEquals(
            SenkoGlyphLayer(alpha = 0f, scale = 0.5f, degrees = 90f) to shown,
            SenkoGlyphSwapStyle.Replace.layers(on = true, reduceMotion = false),
        )
    }

    @Test
    fun glyphSwapUnderReduceMotionOnlyChangesAlpha() {
        val hidden = SenkoGlyphLayer(alpha = 0f, scale = 1f, degrees = 0f)
        for (style in SenkoGlyphSwapStyle.entries) {
            assertEquals("$style off", shown to hidden, style.layers(on = false, reduceMotion = true))
            assertEquals("$style on", hidden to shown, style.layers(on = true, reduceMotion = true))
        }
    }

    @Test
    fun glyphSwapHasNoMemoryOfTheLastTap() {
        for (style in SenkoGlyphSwapStyle.entries) {
            val resting = style.layers(on = false, reduceMotion = false)
            style.layers(on = true, reduceMotion = false)
            assertEquals("$style", resting, style.layers(on = false, reduceMotion = false))
        }
    }
}
