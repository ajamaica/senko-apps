package com.usesenko.app.backup

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/** Unpacked packages and decrypted members left in the cache by a restore that did not finish are removed. */
class BackupRestoreSweepTest {
    @get:Rule val tmp = TemporaryFolder()

    @Test fun leftoverRestoreFoldersAreRemovedAndNothingElse() {
        val cache = tmp.newFolder()
        val unpacked = File(cache, "restore-made-up/contents").apply { mkdirs() }
        File(unpacked, "secrets.json").writeText("{}")
        File(cache, "backup-import-made-up/data").apply { mkdirs() }.resolve("env_vars.json").writeText("[]")
        val other = File(cache, "made-up-other").apply { mkdirs() }
        val file = File(cache, "restore-notes.txt").apply { writeText("made-up") }
        assertEquals(2, BackupRestoreLimits.sweepRestoreFolders(cache))
        assertFalse(File(cache, "restore-made-up").exists())
        assertFalse(File(cache, "backup-import-made-up").exists())
        assertTrue(other.isDirectory)
        assertTrue(file.isFile)
    }

    @Test fun theStartOfTheAppSweepsThem() {
        val startup = File("src/main/java/com/usesenko/app/ApplicationStartup.kt").readText()
        assertTrue("BackupRestoreLimits.sweepRestoreFolders" in startup)
    }
}
