package com.usesenko.app.decks

import org.junit.Assert.assertEquals
import org.junit.Test

/** SlidesLayout picks the Slides shell from the window size (dp). Same rows as iOS SlidesLayoutTests. */
class SlidesLayoutTest {
    private data class Row(val w: Double, val h: Double, val wide: Boolean, val rail: Boolean, val strip: Boolean)
    private val rows = listOf(
        Row(412.0, 915.0, false, false, true),   // Pixel 8 portrait
        Row(915.0, 412.0, false, true, false),  // Pixel 8 landscape
        Row(599.0, 900.0, false, false, true),   // just under wide
        Row(600.0, 480.0, true, true, false),    // wide threshold
        Row(800.0, 450.0, false, false, true),   // wide enough, too short
        Row(700.0, 419.0, false, true, false),  // just under roomy
        Row(560.0, 400.0, false, false, false), // short and narrow: neither
        Row(700.0, 420.0, false, false, true),   // roomy threshold
        Row(700.0, 900.0, true, true, false),     // side panel threshold
        Row(1280.0, 800.0, true, true, false),    // tablet landscape
        Row(344.0, 882.0, false, false, true),   // Fold cover
        Row(673.0, 841.0, true, true, false),    // Fold inner (portrait)
    )

    /**
     * Task 8 fix round 1: on a vertical hinge the editor keeps the reading-start pane with the panel open or closed (the
     * left in LTR, the right in RTL), and the panel takes the other one, where the strip and Aa were.
     */
    @Test fun theEditorKeepsTheReadingStartPaneOnAHinge() {
        assertEquals("LTR, closed" , 0 to -1, SlidesLayout.hingePanes(rtl = false, panelBeyondHinge = false))
        assertEquals("LTR, open", 0 to 1, SlidesLayout.hingePanes(rtl = false, panelBeyondHinge = true))
        assertEquals("RTL, closed", 1 to -1, SlidesLayout.hingePanes(rtl = true, panelBeyondHinge = false))
        assertEquals("RTL, open", 1 to 0, SlidesLayout.hingePanes(rtl = true, panelBeyondHinge = true))
        for (rtl in listOf(false, true)) assertEquals("the canvas never moves (rtl=$rtl)",
            SlidesLayout.hingePanes(rtl, false).first, SlidesLayout.hingePanes(rtl, true).first)
    }

    /** S4 critique #16 (iOS twin testThePhoneStripGivesWayToTheAskCard): on a phone the strip gives way to Ask Senko's card. */
    @Test fun thePhoneStripGivesWayToTheAskCard() {
        val phone = SlidesLayout.chrome(412.0, 915.0)
        assertEquals(true, phone.strip)
        assertEquals(true, SlidesLayout.showsStrip(phone, askOpen = false))
        assertEquals(false, SlidesLayout.showsStrip(phone, askOpen = true))
        val tablet = SlidesLayout.chrome(1280.0, 800.0)
        assertEquals(tablet.strip, SlidesLayout.showsStrip(tablet, askOpen = true))
    }

    @Test fun chromeFollowsOfficeBreakpoints() {
        for (row in rows) {
            val chrome = SlidesLayout.chrome(row.w, row.h)
            val at = "${row.w}x${row.h}"
            assertEquals("wide at $at", row.wide, chrome.wide)
            assertEquals("rail at $at", row.rail, chrome.rail)
            assertEquals("strip at $at", row.strip, chrome.strip)
        }
    }
}
