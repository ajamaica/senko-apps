package com.usesenko.app.decks.office

import androidx.compose.ui.unit.dp
import com.usesenko.app.office.editor.TAB_LEAD
import com.usesenko.app.office.editor.TAB_PADDING
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** The ribbon strip's tab spans and the scroll that shows a tapped tab whole (review m5). */
class SlidesTabStripTest {
    private val words = listOf(40, 60, 100)

    @Test fun spansFollowTheLeadAndThePadding() {
        assertEquals(8 to 80, SlidesTabStrip.span(0, words, lead = 8, padding = 16))
        assertEquals(80 to 172, SlidesTabStrip.span(1, words, lead = 8, padding = 16))
        assertEquals(172 to 304, SlidesTabStrip.span(2, words, lead = 8, padding = 16))
    }

    /** reveal() reads OfficeRibbonTabs' own lead and padding; a change to the shared strip's geometry fails here, on the JVM. */
    @Test fun theStripGeometryIsOfficeRibbonTabs() {
        assertEquals(8.dp, TAB_LEAD)
        assertEquals(16.dp, TAB_PADDING)
    }

    @Test fun aClippedTabScrollsJustEnoughAndAWholeOneStays() {
        // Viewport 200 at 0: tab 2 (172..304) is cut at the right edge, so the strip moves 104 to end at its right.
        assertEquals(104, SlidesTabStrip.scrollToShow(172, 304, value = 0, viewport = 200))
        // Scrolled to 120: tab 1 (80..172) is cut at the left edge, so the strip moves back to its left.
        assertEquals(80, SlidesTabStrip.scrollToShow(80, 172, value = 120, viewport = 200))
        // Wholly shown: no scroll.
        assertNull(SlidesTabStrip.scrollToShow(80, 172, value = 0, viewport = 200))
        assertNull(SlidesTabStrip.scrollToShow(172, 304, value = 104, viewport = 200))
    }
}
