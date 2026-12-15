package com.usesenko.app.office.editor

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.nio.file.Files

/** Old share exports are swept; recent ones stay for the share target. */
class OfficeExportCleanupTest {
    private val hour = OfficeExportCleanup.MAX_AGE_MS
    private val now = 1_800_000_000_000L

    @Test fun onlyFoldersOlderThanAnHourAreStale() {
        assertFalse(OfficeExportCleanup.isStale(now, now))
        assertFalse(OfficeExportCleanup.isStale(now - hour + 1, now))
        assertFalse(OfficeExportCleanup.isStale(now - hour, now))
        assertTrue(OfficeExportCleanup.isStale(now - hour - 1, now))
        // A clock set back makes a folder look new: it stays.
        assertFalse(OfficeExportCleanup.isStale(now + hour * 5, now))
        // An unreadable time (0) is never treated as old.
        assertFalse(OfficeExportCleanup.isStale(0, now))
    }

    @Test fun sweepDeletesStaleFoldersAndKeepsTheRest() {
        val root = Files.createTempDirectory("office-export").toFile()
        try {
            val old = root.resolve("old").apply { mkdirs(); resolve("Doc.pdf").writeText("x") }
            val recent = root.resolve("recent").apply { mkdirs(); resolve("Doc.docx").writeText("x") }
            val loose = root.resolve("note.txt").apply { writeText("x") }
            assertTrue(old.setLastModified(now - 2 * hour))
            assertTrue(recent.setLastModified(now - hour / 2))
            assertTrue(loose.setLastModified(now - 2 * hour))
            assertEquals(1, OfficeExportCleanup.sweep(root, now))
            assertFalse(old.exists())
            assertTrue(recent.resolve("Doc.docx").exists())
            assertTrue(loose.exists())
            // A missing root is nothing to sweep.
            assertEquals(0, OfficeExportCleanup.sweep(root.resolve("missing"), now))
        } finally {
            root.deleteRecursively()
        }
    }

    @Test fun theCameraSweepAlsoDeletesStaleCaptures() {
        val root = Files.createTempDirectory("office-camera").toFile()
        try {
            val old = root.resolve("old.jpg").apply { writeText("x") }
            val recent = root.resolve("recent.jpg").apply { writeText("x") }
            assertTrue(old.setLastModified(now - 2 * hour))
            assertTrue(recent.setLastModified(now - hour / 2))
            // The export sweep leaves plain files alone; the camera's removes the stale ones.
            assertEquals(0, OfficeExportCleanup.sweep(root, now))
            assertEquals(1, OfficeExportCleanup.sweep(root, now, files = true))
            assertFalse(old.exists())
            assertTrue("a capture the camera may still be writing stays", recent.exists())
        } finally {
            root.deleteRecursively()
        }
    }
}
