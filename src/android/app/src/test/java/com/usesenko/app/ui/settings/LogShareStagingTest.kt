package com.usesenko.app.ui.settings

import java.io.File
import java.nio.file.Files
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The copy of a log file a share hands to another app
 * (docs/cleanroom/android/settings-backup-storage-holes.md, "Fixed after the
 * rewrite", P1): staged and swept like the other shared files. Made-up
 * content, temporary folders.
 */
class LogShareStagingTest {
    private fun cache(): File = Files.createTempDirectory("made-up-cache").toFile()
    private val log = SharedSecretFiles.Kind.Log
    private val hour = 60 * 60 * 1000L

    private fun logFile(cache: File, name: String, bytes: ByteArray): File =
        File(File(cache, "made-up-logs"), name).apply { parentFile!!.mkdirs(); writeBytes(bytes) }

    @Test fun p1_aLogShareCopiesTheFileIntoItsOwnFolderAndLeavesTheLogWhereItIs() {
        val cache = cache()
        try {
            val bytes = "made-up line é🙂\n".repeat(5000).toByteArray()
            val source = logFile(cache, "senko-2026-01-01.log", bytes)
            val staged = SharedSecretFiles.stageCopy(cache, log, source)
            assertEquals(File(cache, "shared/log-export/senko-2026-01-01.log"), staged)
            assertArrayEquals(bytes, staged!!.readBytes())
            assertArrayEquals("the log itself is untouched", bytes, source.readBytes())
            assertEquals("no temporary file is left", listOf("senko-2026-01-01.log"), SharedSecretFiles.folder(cache, log).list()!!.toList())
        } finally { cache.deleteRecursively() }
    }

    @Test fun p1_aNewShareOfAnyKindRemovesTheEarlierLogCopy() {
        val cache = cache()
        try {
            val first = SharedSecretFiles.stageCopy(cache, log, logFile(cache, "senko-2026-01-01.log", byteArrayOf(1)))!!
            val second = SharedSecretFiles.stageCopy(cache, log, logFile(cache, "crash-2026-01-02.log", byteArrayOf(2)))!!
            assertFalse("the earlier copy is gone", first.exists())
            assertEquals(listOf("crash-2026-01-02.log"), SharedSecretFiles.folder(cache, log).list()!!.toList())
            SharedSecretFiles.stage(cache, SharedSecretFiles.Kind.Service, "made-up-mcp.json", "{}")
            assertFalse("a share of another kind removes it too", second.exists())
        } finally { cache.deleteRecursively() }
    }

    @Test fun p1_theSweepAtStartRemovesALogCopyOlderThanAnHourAndLeavesAYoungerOne() {
        val cache = cache()
        try {
            val now = 10 * hour
            val folder = SharedSecretFiles.folder(cache, log).apply { mkdirs() }
            val stale = File(folder, "senko-2026-01-01.log").apply { writeText("made-up"); setLastModified(now - hour) }
            val fresh = File(folder, "senko-2026-01-02.log").apply { writeText("made-up"); setLastModified(now - hour + 60_000) }
            assertEquals(1, SharedSecretFiles.sweepAtStart(cache, now))
            assertFalse(stale.exists())
            assertTrue(fresh.exists())
        } finally { cache.deleteRecursively() }
    }

    @Test fun p1_aNameThatIsNotAPlainFileNameIsMadeOneAndAMissingLogGivesNoCopy() {
        val cache = cache()
        try {
            val odd = logFile(cache, "made up & log.log", byteArrayOf(3))
            assertEquals(File(cache, "shared/log-export/made_up___log.log"), SharedSecretFiles.stageCopy(cache, log, odd))
            assertNull(SharedSecretFiles.stageCopy(cache, log, File(cache, "made-up-logs/missing.log")))
            assertTrue("nothing is left behind by the failed copy", SharedSecretFiles.folder(cache, log).list().isNullOrEmpty())
        } finally { cache.deleteRecursively() }
    }

    @Test fun p1_theFileProviderServesTheShareFolderAndNoLongerTheLogFolderItself() {
        val paths = File("src/main/res/xml/file_provider_paths.xml").readText()
        assertTrue(paths.contains("<cache-path name=\"shared\" path=\"shared/\""))
        assertFalse("the log folder must not be reachable through the file provider", Regex("path=\"logs/?\"").containsMatchIn(paths))
    }
}
