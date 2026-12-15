package com.usesenko.app.decks

import com.usesenko.app.office.core.OfficeLayout
import org.junit.Assert.assertEquals
import org.junit.Test

/** SlidesLayout picks the Slides shell from the window size (dp). Same rows as iOS SlidesLayoutTests. */
class SlidesLayoutTest {
    private data class Row(val w: Double, val h: Double, val wide: Boolean, val rail: Boolean, val strip: Boolean, val beside: Boolean, val title: Boolean)
    private val rows = listOf(
        Row(412.0, 915.0, false, false, true, false, true),   // Pixel 8 portrait
        Row(915.0, 412.0, false, true,  false, true, false),  // Pixel 8 landscape
        Row(599.0, 900.0, false, false, true, false, true),   // just under wide
        Row(600.0, 480.0, true, true, false, false, true),    // wide threshold
        Row(800.0, 450.0, false, false, true, false, true),   // wide enough, too short
        Row(700.0, 419.0, false, true,  false, true, false),  // just under roomy
        Row(560.0, 400.0, false, false, false, false, false), // short and narrow: neither
        Row(700.0, 420.0, false, false, true, false, true),   // roomy threshold
        Row(700.0, 900.0, true, true, false, true, true),     // side panel threshold
        Row(1280.0, 800.0, true, true, false, true, true),    // tablet landscape
        Row(344.0, 882.0, false, false, true, false, true),   // Fold cover
        Row(673.0, 841.0, true, true, false, false, true),    // Fold inner (portrait)
    )

    /** Review m3: on a fold's two panes a "pane" request goes to the second pane, never to a hidden Aa flag. */
    @Test fun aPaneRequestGoesWhereTheFormatPaneIs() {
        val phone = SlidesLayout.chrome(412.0, 915.0)
        val tablet = SlidesLayout.chrome(1280.0, 800.0)
        assertEquals(SlidesLayout.PaneTarget.AA, SlidesLayout.paneTarget(phone, hinged = false))
        assertEquals(SlidesLayout.PaneTarget.HINGE_PANEL, SlidesLayout.paneTarget(phone, hinged = true))
        assertEquals(SlidesLayout.PaneTarget.RIBBON_HOME, SlidesLayout.paneTarget(tablet, hinged = false))
        assertEquals(SlidesLayout.PaneTarget.RIBBON_HOME, SlidesLayout.paneTarget(tablet, hinged = true))
    }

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
            assertEquals("inspector beside at $at", row.beside, chrome.inspectorBeside)
            assertEquals("title row at $at", row.title, chrome.showsTitleRow)
            assertEquals("redo in bar at $at", row.wide, chrome.redoInBar)
            assertEquals(OfficeLayout.SIDE_PANEL_WIDTH, chrome.inspectorWidth, 0.0)
            assertEquals("formatBeside at $at", row.beside && !row.wide, chrome.formatBeside)
            assertEquals("play in bar at $at (phones in portrait put it in ⋯)", row.w >= 480.0, chrome.playInBar)
        }
    }
}
