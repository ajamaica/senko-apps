package com.usesenko.app.office.sheets

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** The grid's dark-mode colour rule (shared with iOS): cells darken, file fills and their text don't. */
class SheetPaletteTest {
    // Senko's dark surface, ink, and outline colors (ui/theme/SenkoTheme.kt).
    private val surface = 0xFF201E1A.toInt()
    private val ink = 0xFFF2EADF.toInt()
    private val line = 0xFF534A3F.toInt()
    private val dark = SheetPalette(true, surface, ink, line)
    private val light = SheetPalette(false, SheetPalette.WHITE, SheetPalette.BLACK, SheetPalette.LIGHT_GRIDLINE)

    @Test fun lightModeDrawsTheFileAsItIs() {
        assertEquals(SheetPalette.WHITE, light.background)
        assertEquals(SheetPalette.BLACK, light.text(null, filled = false))
        assertEquals(0xFF7F0000.toInt(), light.text(0xFF7F0000.toInt(), filled = false))
        assertEquals(SheetPalette.BLACK, light.border(null, nextToFill = false))
        assertEquals(SheetPalette.LIGHT_GRIDLINE, light.gridline)
    }

    @Test fun cellsWithoutAFillDrawOnTheDarkSurfaceWithDarkGridlines() {
        assertEquals(surface, dark.background)
        assertEquals(surface, dark.background(null))
        assertEquals(line, dark.gridline)
    }

    @Test fun automaticTextIsTheDarkInk() {
        assertEquals(ink, dark.text(null, filled = false))
    }

    @Test fun blackTextBecomesTheDarkInk() {
        assertEquals(ink, dark.text(SheetPalette.BLACK, filled = false))
    }

    /** Red keeps its hue: pure red already reads (4.2:1) and stays; a dark red is lightened to 3:1, still red. */
    @Test fun redStaysRedButBrighterWhenItWouldNotRead() {
        val red = 0xFFFF0000.toInt()
        assertTrue(SheetPalette.contrast(red, surface) >= 3.0)
        assertEquals(red, dark.text(red, filled = false))
        val darkRed = 0xFFC00000.toInt()
        assertTrue("dark red is under 3:1 on the surface", SheetPalette.contrast(darkRed, surface) < 3.0)
        val shown = dark.text(darkRed, filled = false)
        assertTrue("now 3:1", SheetPalette.contrast(shown, surface) >= 3.0)
        val (hue, saturation, lightness) = SheetPalette.hsl(shown)
        assertEquals("same hue", 0.0, hue, 1.0)
        assertEquals("same saturation", 1.0, saturation, 0.02)
        assertTrue("lighter", lightness > SheetPalette.hsl(darkRed).third)
        // Only as far as it needs: a step darker would be under 3:1.
        assertTrue(SheetPalette.contrast(SheetPalette.fromHsl(hue, saturation, lightness - 0.02), surface) < 3.0)
    }

    /** An explicit fill stays exactly, and text on it keeps the file's colour; automatic text there stays black. */
    @Test fun explicitFillsAndTheirTextStayAsTheFileHasThem() {
        val yellow = 0xFFFFFF00.toInt()
        assertEquals(yellow, dark.background(yellow))
        assertEquals(SheetPalette.BLACK, dark.text(null, filled = true))
        val navy = 0xFF1F3864.toInt()
        assertEquals("unreadable on the dark surface, but the file chose it for this fill", navy, dark.text(navy, filled = true))
    }

    @Test fun bordersDarkenOnlyAwayFromFills() {
        val automatic = dark.border(null, nextToFill = false)
        assertEquals("ink", ink and 0xFFFFFF, automatic and 0xFFFFFF)
        assertEquals("at reduced alpha", SheetPalette.BORDER_ALPHA, automatic ushr 24)
        assertEquals("black too", automatic, dark.border(SheetPalette.BLACK, nextToFill = false))
        val blue = 0xFF0000C0.toInt()
        assertTrue(SheetPalette.contrast(dark.border(blue, nextToFill = false), surface) >= 3.0)
        assertEquals("next to a fill: as the file has it", SheetPalette.BLACK, dark.border(null, nextToFill = true))
        assertEquals(blue, dark.border(blue, nextToFill = true))
    }

    @Test fun hslRoundTrips() {
        for (color in listOf(0xFF2E7D4F.toInt(), 0xFFAF451F.toInt(), 0xFF808080.toInt(), 0xFF00FFFF.toInt())) {
            val (h, s, l) = SheetPalette.hsl(color)
            assertEquals(color, SheetPalette.fromHsl(h, s, l))
        }
    }
}
