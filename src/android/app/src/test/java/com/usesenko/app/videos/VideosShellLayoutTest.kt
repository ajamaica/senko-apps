package com.usesenko.app.videos

import com.usesenko.app.ui.components.SenkoToolStripMetrics
import com.usesenko.app.ui.shell.ShellMetrics
import com.usesenko.app.ui.shell.studio.StudioForm
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** How Videos lays out in the studio shell's box ([VideosShellLayout]): the form, the monitor's height and the sheets'. */
class VideosShellLayoutTest {
    private val bar = ShellMetrics.bar.value

    /** A box [width] × [visible] under the bar with insets of 50 and 24; the keyboard takes [keyboard] of it. */
    private fun layout(width: Float, visible: Float, keyboard: Float = 0f, crease: Float? = null, fontScale: Float = 1f): VideosShellLayout {
        val bottom = if (keyboard > 0f) 0f else 24f
        return VideosShellLayout(width, 50f + bar + visible - keyboard + bottom, 50f, bottom, keyboard, keyboard > 0f, crease?.plus(50f + bar), fontScale, 700f)
    }

    @Test fun phone() {
        val phone = layout(411f, 800f)
        assertEquals(StudioForm.Compact, phone.form)
        assertFalse(phone.scrolls)
        assertNull("only a half-open fold caps the sheets", phone.sheetMost)
        // The strip and the context bar are counted whether or not a clip is selected.
        assertEquals(VideosLayout.compactMonitorHeight(411f, 800f - SenkoToolStripMetrics.STRIP - 48f), phone.monitorMost!!, 0.01f)
        val short = layout(411f, 560f)
        assertTrue("a shorter phone's monitor gives way to the timeline", short.monitorMost!! < phone.monitorMost!!)
    }

    @Test fun largeTextScrollsWithASmallMonitor() {
        val large = layout(411f, 800f, fontScale = 2f)
        assertEquals(StudioForm.Compact, large.form)
        assertTrue(large.scrolls)
        assertEquals(200f, large.monitorMost!!, 0.01f)
        assertEquals((500f - SenkoToolStripMetrics.STRIP) * 0.3f, layout(411f, 500f, fontScale = 2f).monitorMost!!, 0.01f)
        assertEquals("no side columns at large text", StudioForm.Compact, layout(852f, 780f, fontScale = 1.5f).form)
    }

    @Test fun wide() {
        val wide = layout(852f, 780f)
        assertEquals(StudioForm.Wide, wide.form)
        assertFalse(wide.scrolls)
        assertEquals(VideosLayout.wideTopRow(852f, 780f) - VideosLayout.VIEWER_BAR_HEIGHT, wide.monitorMost!!, 0.01f)
    }

    /** Typing never changes what is being edited: the keyboard's height counts as room. */
    @Test fun theKeyboardKeepsTheForm() {
        assertEquals(StudioForm.Wide, layout(852f, 780f, keyboard = 380f).form)
        assertEquals(StudioForm.Compact, layout(411f, 800f, keyboard = 320f).form)
        assertEquals(VideosLayoutMode.TABLETOP, layout(852f, 780f, keyboard = 320f, crease = 380f).mode)
        assertEquals(layout(852f, 780f, crease = 380f).sheetMost!!, layout(852f, 780f, keyboard = 320f, crease = 380f).sheetMost!!, 0.01f)
    }

    @Test fun landscape() {
        val phone = layout(840f, 290f)
        assertEquals(StudioForm.Landscape, phone.form)
        assertEquals(840f * 0.42f, phone.landscapeStageWidth, 0.01f)
        // Ask Senko's sheet leaves the picture 48 and the play bar.
        assertEquals(290f - VideosLayout.VIEWER_BAR_HEIGHT - 48f, phone.askReserveMost, 0.01f)
        assertEquals("never less than nothing", 0f, layout(840f, 80f).askReserveMost, 0.01f)
    }

    /** A half-open fold: the picture ends 8 above the crease and the flat half starts 8 below, from the shell's own top. */
    @Test fun tabletop() {
        val fold = layout(852f, 700f, crease = 330f)
        assertEquals(StudioForm.Tabletop(upper = 322f + 50f + bar, flatTop = 338f + 50f + bar), fold.form)
        assertFalse(fold.scrolls)
        assertEquals("a sheet stays on the flat half", 700f - 338f, fold.sheetMost!!, 0.01f)
        assertTrue("a flat half too short for the play bar and the timeline", layout(852f, 700f, crease = 540f).scrolls)
        assertTrue(layout(852f, 700f, crease = 330f, fontScale = 1.5f).scrolls)
        // The keyboard squeezes the upper half, never past what the picture needs.
        val typing = layout(852f, 700f, keyboard = 320f, crease = 330f).form as StudioForm.Tabletop
        assertTrue(typing.upper < 322f + 50f + bar)
        assertTrue(typing.upper >= VideosLayout.TABLETOP_MIN_ABOVE - VideosLayout.TABLETOP_CREASE_GAP + 50f + bar)
    }
}
