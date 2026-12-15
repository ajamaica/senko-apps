package com.usesenko.app.crash

import com.usesenko.app.logging.LogPathRoots
import java.io.File
import java.nio.file.Files
import java.util.zip.ZipFile
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The zip a crash report is sent or saved as passes every line of its logs through the log redaction:
 * credentials, the hidden parts of addresses and host paths, whenever the line was written. Made-up values only.
 */
class CrashReportRedactionTest {
    @Test fun everyLineOfTheZipIsRedactedAndPlainLinesStayAsTheyWere() {
        val cache = Files.createTempDirectory("made-up-cache").toFile()
        val before = LogPathRoots.sharedStorage
        try {
            LogPathRoots.sharedStorage = { listOf("/storage/emulated/0") }
            LogPathRoots.invalidate()
            val log = File(File(cache, "made-up-logs"), "senko-2026-01-01.log").apply {
                parentFile!!.mkdirs()
                writeText(listOf(
                    "[10:00:00.000] [INFO] [Made] plain line",
                    "[LOGCAT] 01-01 D/OkHttp(1): Authorization: Bearer madeUpBearerValue1234567890abcdef",
                    "[STDERR] connect https://made:madeUpPassword@api.stub.invalid/v1?key=madeUpQueryKey failed",
                    "open /storage/emulated/0/Download/made-up.pdf failed",
                    "",
                    "no newline at the end",
                ).joinToString("\n"))
            }
            val zip = CrashReportFiles.archiveInto(cache, listOf(log)) { true }
            val text = ZipFile(zip).use { it.getInputStream(it.getEntry(log.name)).readBytes().toString(Charsets.UTF_8) }
            val lines = text.split("\n")
            assertEquals(6, lines.size)
            assertEquals("[10:00:00.000] [INFO] [Made] plain line", lines[0])
            assertEquals("", lines[4])
            assertEquals("no newline at the end", lines[5])
            for (secret in listOf("madeUpBearerValue", "madeUpPassword", "madeUpQueryKey", "/storage/emulated/0")) {
                assertFalse("$secret in\n$text", secret in text)
            }
            assertTrue(text, "<shared-storage>/Download/made-up.pdf" in lines[3])
            assertTrue(text, "api.stub.invalid" in lines[2])
        } finally {
            LogPathRoots.sharedStorage = before
            LogPathRoots.invalidate()
            cache.deleteRecursively()
        }
    }
}
