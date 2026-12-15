package com.usesenko.app.crash

import java.io.File
import java.nio.file.Files
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.zip.ZipFile
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/** The crash report zip is made off the main thread, and a very long log line is cut at the redaction window. */
class CrashReportBackgroundTest {
    @Test fun theZipIsMadeOnAnotherThreadAndItsResultHandedBackThroughMain() {
        val caller = Thread.currentThread()
        var workThread: Thread? = null
        var handedBack: Thread? = null
        val handedThroughMain = mutableListOf<Runnable>()
        val done = CountDownLatch(1)
        CrashReportDispatch.offMain(
            work = { workThread = Thread.currentThread(); "made-up.zip" },
            main = { handedThroughMain += it; it.run() },
        ) { result ->
            handedBack = Thread.currentThread()
            assertEquals("made-up.zip", result.getOrThrow())
            done.countDown()
        }
        assertTrue(done.await(10, TimeUnit.SECONDS))
        assertNotSame(caller, workThread)
        assertEquals(1, handedThroughMain.size)
        assertSame(workThread, handedBack)
    }

    @Test fun aFailureIsHandedBackToo() {
        val done = CountDownLatch(1)
        var failure: Throwable? = null
        CrashReportDispatch.offMain(work = { error("made-up") }, main = Runnable::run) { failure = it.exceptionOrNull(); done.countDown() }
        assertTrue(done.await(10, TimeUnit.SECONDS))
        assertEquals("made-up", failure?.message)
    }

    @Test fun aLineLongerThanTheRedactionWindowIsCutAndTheNextLineKept() {
        val cache = Files.createTempDirectory("made-up-cache").toFile()
        try {
            val log = File(File(cache, "made-up-logs"), "senko-2026-01-01.log").apply {
                parentFile!!.mkdirs()
                writeText("x".repeat(5 * 1024 * 1024) + "\nnext line\n")
            }
            val zip = CrashReportFiles.archiveInto(cache, listOf(log), { it }) { true }
            val lines = ZipFile(zip).use { it.getInputStream(it.getEntry(log.name)).readBytes().toString(Charsets.UTF_8) }.split("\n")
            assertEquals(CrashReportFiles.REPORT_LINE_CHARS, lines[0].length)
            assertEquals("next line", lines[1])
        } finally { cache.deleteRecursively() }
    }
}
