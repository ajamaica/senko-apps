package com.usesenko.app.code

import com.usesenko.app.code.core.CodeTabs
import com.usesenko.app.code.ui.CodeNotice
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * [CodeTabs]: preview tabs, the 20-tab limit, closing, and paths that move or vanish. The engine side (rename, a file
 * deleted on disk, save writing it again) is in androidTest CodeFilesTest. iOS twin: SenkoTests/Code/CodeTabsTests.swift.
 */
class CodeTabsTest {
    private fun CodeTabs.paths() = open.map { it.path }

    private fun CodeTabs.markDirty(path: String, dirty: Boolean = true) {
        val index = open.indexOfFirst { it.path == path }
        this[index] = this[index].copy(dirty = dirty)
    }

    @Test
    fun previewTabIsReplacedAndPinnedTabStays() {
        val tabs = CodeTabs()
        val a = tabs.open("a.swift", preview = true)
        assertEquals(a, tabs.active)
        assertTrue(tabs.open.single().preview)
        // The next preview takes the preview's place.
        val b = tabs.open("b.swift", preview = true)!!
        assertEquals(listOf("b.swift"), tabs.paths())
        assertEquals(b, tabs.active)
        // Pinned (a double tap, or an edit), it stays when another preview opens.
        tabs.pin(b)
        val c = tabs.open("c.swift", preview = true)
        assertEquals(listOf("b.swift", "c.swift"), tabs.paths())
        assertEquals(c, tabs.active)
        // Opening an open file shows its tab; opened as a pin, it pins it.
        assertEquals(b, tabs.open("b.swift", preview = true))
        assertEquals(b, tabs.active)
        assertEquals(c, tabs.open("c.swift", preview = false))
        assertEquals(listOf(false, false), tabs.open.map { it.preview })
        // A preview with unsaved edits isn't replaced: it is kept, and the new preview goes after it.
        tabs.open("d.swift", preview = true)
        tabs.markDirty("d.swift")
        tabs.open("e.swift", preview = true)
        assertEquals(listOf("b.swift", "c.swift", "d.swift", "e.swift"), tabs.paths())
        assertEquals(listOf(false, false, false, true), tabs.open.map { it.preview })
    }

    @Test
    fun closeReturnsNeighbourAsActive() {
        val tabs = CodeTabs()
        val a = tabs.open("a", preview = false)!!
        val b = tabs.open("b", preview = false)!!
        val c = tabs.open("c", preview = false)!!
        tabs.active = b
        // The active tab's right neighbour takes over; at the end, its left one.
        assertEquals(c, tabs.close(b))
        assertEquals(a, tabs.close(c))
        // Closing another tab keeps the active one.
        val d = tabs.open("d", preview = false)!!
        tabs.active = a
        assertEquals(a, tabs.close(d))
        assertNull(tabs.close(a))
        assertTrue(tabs.open.isEmpty())
        assertNull(tabs.active)
    }

    @Test
    fun tabLimitClosesOldestCleanUnpinned() {
        val tabs = CodeTabs()
        val ids = (0 until CodeTabs.LIMIT).map { tabs.open("f$it.swift", preview = false)!! }
        assertEquals(20, tabs.open.size)
        // f0 is shown again, and f1 has unsaved edits: the least recently used clean tab other than the active one is f2.
        tabs.activate(ids[0])
        tabs.markDirty("f1.swift")
        val twentyFirst = tabs.open("new.swift", preview = false)
        assertNotNull(twentyFirst)
        assertEquals(20, tabs.open.size)
        assertFalse("f2.swift" in tabs.paths())
        assertTrue("f0.swift" in tabs.paths())
        assertTrue("a dirty tab is never closed by the limit", "f1.swift" in tabs.paths())
        assertEquals(twentyFirst, tabs.active)
        // A kept tab closes as readily as a preview would: next goes f3.
        assertNotNull(tabs.open("next.swift", preview = true))
        assertFalse("f3.swift" in tabs.paths())
        // Every other tab dirty (the preview too): nothing opens and nothing changes; the dirty preview stays a preview.
        tabs.activate(ids[0])
        for (tab in tabs.open) if (tab.id != tabs.active) tabs.markDirty(tab.path)
        val before = tabs.copy()
        assertNull(tabs.open("more.swift", preview = false))
        assertNull(tabs.open("more.swift", preview = true))
        assertEquals(before, tabs)
        assertTrue(tabs.open.first { it.path == "next.swift" }.preview)
        // With one other tab clean again, the open goes ahead and closes that one.
        tabs.markDirty("f5.swift", dirty = false)
        assertNotNull(tabs.open("more.swift", preview = false))
        assertFalse("f5.swift" in tabs.paths())
        assertEquals(20, tabs.open.size)
    }

    @Test
    fun renameAndDeleteUpdateTabs() {
        val tabs = CodeTabs()
        tabs.open("src/a.swift", preview = false)
        tabs.open("src/lib/b.swift", preview = false)
        tabs.open("srcx/c.swift", preview = false)
        tabs.renamed("src", "app")
        assertEquals(listOf("app/a.swift", "app/lib/b.swift", "srcx/c.swift"), tabs.paths())
        tabs.renamed("app/a.swift", "app/z.swift")
        assertEquals(listOf("app/z.swift", "app/lib/b.swift", "srcx/c.swift"), tabs.paths())
        // Deleted outside the app: a clean tab closes, a dirty one stays as unsaved with a notice.
        tabs.markDirty("app/lib/b.swift")
        tabs.deleted("app")
        assertEquals(listOf("app/lib/b.swift", "srcx/c.swift"), tabs.paths())
        assertEquals(CodeNotice.DeletedOnDisk, tabs.open[0].notice)
        assertNull(tabs.open[1].notice)
        // A copy is independent of the tabs it came from.
        val copy = tabs.copy()
        copy.close(copy.open[0].id)
        assertEquals(2, tabs.open.size)
        assertEquals(1, copy.open.size)
    }
}
