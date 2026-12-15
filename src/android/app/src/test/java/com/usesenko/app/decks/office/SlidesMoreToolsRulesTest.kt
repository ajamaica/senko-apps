package com.usesenko.app.decks.office

import com.usesenko.app.decks.SlidesColorChoice
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** More Tools' one-shot banner rule, the scroll-to-group index and the form colour tick (the composables' pure parts). */
class SlidesMoreToolsRulesTest {
    @Test fun aRunIsReportedOnlyWhenItStarted() {
        var ran = 0
        assertFalse("busy: the model would drop it, so nothing runs or reports", SlidesOneShot.start({ true }) { ran++ })
        assertEquals(0, ran)
        assertTrue(SlidesOneShot.start({ false }) { ran++ })
        assertEquals(1, ran)
    }

    @Test fun dismissClearsOnlyThisScreensFailure() {
        assertNull(SlidesOneShot.errorAfterDismiss("Unknown command", "Unknown command"))
        assertEquals("a newer error from elsewhere stays", "Disk full", SlidesOneShot.errorAfterDismiss("Disk full", "Unknown command"))
        assertNull(SlidesOneShot.errorAfterDismiss(null, "Unknown command"))
    }

    @Test fun headerIndexFollowsTheCurrentSections() {
        fun entry(i: Int, group: String) = SlideMoreTools.Entry(i, "c$i", "Label $i", group)
        val all = listOf("Home" to listOf(entry(0, "Home"), entry(1, "Home")), "Transitions" to listOf(entry(2, "Transitions")), "Media" to listOf(entry(3, "Media")))
        assertEquals(0, SlideMoreTools.headerIndex(all, "Home"))
        assertEquals(3, SlideMoreTools.headerIndex(all, "Transitions"))
        assertEquals(5, SlideMoreTools.headerIndex(all, "Media"))
        // A restored search that left fewer sections: the index is of those sections, or none when the group is gone.
        val searched = listOf("Media" to listOf(entry(3, "Media")))
        assertEquals(0, SlideMoreTools.headerIndex(searched, "Media"))
        assertNull(SlideMoreTools.headerIndex(searched, "Transitions"))
        assertNull(SlideMoreTools.headerIndex(emptyList(), "Home"))
    }

    /** Item 13: one chance to jump, when the catalog is first there; a restored search that hides the group spends it. */
    @Test fun moreToolsJumpsToItsGroupOnlyOnFirstAvailability() {
        data class Case(val scrolled: Boolean, val ready: Boolean, val header: Int?, val jump: Int?, val done: Boolean, val why: String)
        listOf(
            Case(false, false, 5, null, false, "no catalog yet: wait, the chance is not spent"),
            Case(false, true, 5, 5, true, "the catalog arrives with the group: jump to its header"),
            Case(false, true, null, null, true, "a restored search hides the group: no jump, and the chance is spent"),
            Case(true, true, 5, null, true, "a later search reveals the group: no jump"),
            Case(true, false, 5, null, true, "already had its chance: nothing changes"),
        ).forEach { c ->
            var asked = false
            val result = SlideMoreTools.firstJump(c.scrolled, c.ready) { asked = true; c.header }
            assertEquals(c.why, c.jump to c.done, result)
            assertEquals("${c.why}: header looked up only when it can be used", !c.scrolled && c.ready, asked)
        }
    }

    @Test fun aSwatchTicksOnlyForAWholeVisibleCode() {
        assertTrue(SlidesColorChoice.selects("#C00000", "C00000"))
        assertTrue(SlidesColorChoice.selects("#c00000", "C00000"))
        assertTrue(SlidesColorChoice.selects("#c00000ff", "C00000"))
        assertTrue(SlidesColorChoice.selects("#C0000080", "C00000"))
        listOf("#C0000", "#C00000F", "#C000001", "#C00000junk", "#C0000000", "C00000", "#C00000FFF", "", "accent1", "#4472C4")
            .forEach { assertFalse(it, SlidesColorChoice.selects(it, "C00000")) }
        assertTrue(SlidesColorChoice.selects("ACCENT2", 2))
        assertFalse(SlidesColorChoice.selects("accent2", 3))
    }
}
