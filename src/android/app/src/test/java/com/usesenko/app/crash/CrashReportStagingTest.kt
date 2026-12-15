package com.usesenko.app.crash

import com.usesenko.app.ui.settings.SharedSecretFiles
import java.io.File
import java.nio.file.Files
import java.util.zip.ZipFile
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The zip of log files the crash-recovery dialog sends: staged and swept like
 * every other file a share hands to another app. Made-up content, temporary
 * folders.
 */
class CrashReportStagingTest {
    private fun cache(): File = Files.createTempDirectory("made-up-cache").toFile()
    private val hour = 60 * 60 * 1000L
    private fun log(cache: File, name: String) = File(File(cache, "made-up-logs"), name).apply { parentFile!!.mkdirs(); writeText("made-up $name") }

    @Test fun theZipIsStagedInItsOwnSweptFolderAndHoldsTheChosenFiles() {
        val cache = cache()
        try {
            val zip = CrashReportFiles.archiveInto(cache, listOf(log(cache, "crash-1.log"), log(cache, "senko-2026-01-01.log"))) { true }
            assertEquals(SharedSecretFiles.folder(cache, SharedSecretFiles.Kind.CrashReport), zip.parentFile)
            assertEquals(File(cache, "shared/crash-export"), zip.parentFile)
            assertTrue(zip.name, zip.name.matches(Regex("senko-logs-\\d{8}-\\d{6}\\.zip")))
            ZipFile(zip).use { read ->
                assertEquals(listOf("crash-1.log", "senko-2026-01-01.log"), read.entries().toList().map { it.name })
                assertEquals("made-up crash-1.log", read.getInputStream(read.getEntry("crash-1.log")).readBytes().toString(Charsets.UTF_8))
            }
        } finally { cache.deleteRecursively() }
    }

    @Test fun aNewZipOrAnyOtherShareRemovesTheEarlierOne() {
        val cache = cache()
        try {
            val folder = SharedSecretFiles.folder(cache, SharedSecretFiles.Kind.CrashReport)
            val earlier = File(folder, "senko-logs-20260101-000000.zip").apply { parentFile!!.mkdirs(); writeText("made-up") }
            val zip = CrashReportFiles.archiveInto(cache, listOf(log(cache, "crash-1.log"))) { true }
            assertFalse(earlier.exists())
            assertEquals(listOf(zip.name), folder.list()!!.toList())
            SharedSecretFiles.stage(cache, SharedSecretFiles.Kind.Service, "made-up-mcp.json", "{}")
            assertFalse("a share of another kind removes it too", zip.exists())
        } finally { cache.deleteRecursively() }
    }

    @Test fun theStartOfTheAppRemovesAnOldZipAndTheOnesOlderVersionsLeftInTheShareFolder() {
        val cache = cache()
        try {
            val now = 10 * hour
            val folder = SharedSecretFiles.folder(cache, SharedSecretFiles.Kind.CrashReport).apply { mkdirs() }
            val stale = File(folder, "senko-logs-20260101-000000.zip").apply { writeText("x"); setLastModified(now - hour) }
            val fresh = File(folder, "senko-logs-20260101-000001.zip").apply { writeText("x"); setLastModified(now - 60_000) }
            // Where older versions wrote the zip, beside files of other features that are not theirs to remove.
            val share = File(cache, "share").apply { mkdirs() }
            val leftover = File(share, "senko-logs-20250101-000000.zip").apply { writeText("x"); setLastModified(now - 2 * hour) }
            val other = File(share, "made-up-picture.png").apply { writeText("x"); setLastModified(now - 2 * hour) }
            assertEquals(2, SharedSecretFiles.sweepAtStart(cache, now))
            assertFalse(stale.exists()); assertFalse(leftover.exists())
            assertTrue(fresh.exists()); assertTrue(other.exists())
        } finally { cache.deleteRecursively() }
    }

    @Test fun aFileThatIsNoLongerEligibleLeavesNoZipBehind() {
        val cache = cache()
        try {
            val failure = runCatching { CrashReportFiles.archiveInto(cache, listOf(log(cache, "crash-1.log"))) { false } }.exceptionOrNull()
            assertTrue(failure is java.io.IOException)
            assertTrue(SharedSecretFiles.folder(cache, SharedSecretFiles.Kind.CrashReport).list().isNullOrEmpty())
        } finally { cache.deleteRecursively() }
    }
}
