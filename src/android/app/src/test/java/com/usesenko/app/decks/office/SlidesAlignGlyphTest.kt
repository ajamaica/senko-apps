package com.usesenko.app.decks.office

import androidx.compose.ui.unit.LayoutDirection
import com.usesenko.app.decks.office.SlideRibbon.Tool
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Task 7b fix round 1: the selected alignment glyph is the physical one in every direction; numbering uses the RTL glyph. */
class SlidesAlignGlyphTest {
    @Test fun selectedAlignmentShowsItsPhysicalGlyphInRtl() {
        val left = SlideSelectionFormat(align = SlideSelectionFormat.Align.LEFT)
        assertEquals(true, SlideRibbon.isOn(Tool.ALIGN_LEFT, left))
        for (direction in LayoutDirection.entries) {
            val glyph = SlidesIcons.tool(Tool.ALIGN_LEFT, direction)
            assertEquals("Outlined.FormatAlignLeft", glyph.name)
            assertFalse("align left never mirrors ($direction)", glyph.autoMirror)
            assertFalse(SlidesIcons.tool(Tool.ALIGN_RIGHT, direction).autoMirror)
            assertEquals("Outlined.FormatAlignRight", SlidesIcons.tool(Tool.ALIGN_RIGHT, direction).name)
        }
    }

    @Test fun numberingUsesMaterialsRtlGlyphBesideMirroredBullets() {
        assertEquals("Outlined.FormatListNumberedRtl", SlidesIcons.tool(Tool.NUMBERING, LayoutDirection.Rtl).name)
        assertEquals("Outlined.FormatListNumbered", SlidesIcons.tool(Tool.NUMBERING, LayoutDirection.Ltr).name)
        assertTrue(SlidesIcons.tool(Tool.BULLETS, LayoutDirection.Rtl).autoMirror)
    }
}
