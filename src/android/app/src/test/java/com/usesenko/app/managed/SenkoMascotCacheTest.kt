package com.usesenko.app.managed

import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.time.LocalDate
import kotlin.coroutines.coroutineContext
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.*
import org.junit.Test

class SenkoMascotCacheTest {
    private val directory: File = Files.createTempDirectory("mascot").toFile()
    private var day = LocalDate.parse("2026-12-10")
    private var nextCheck = 0L
    private var now = 100L * 60 * 60 * 1000
    private val christmas = SenkoMascotEvent("christmas", "2026-12-20", "2026-12-26", "christmas.png")

    private fun cache(
        events: suspend () -> List<SenkoMascotEvent> = { listOf(christmas) },
        image: suspend (String) -> ByteArray? = { byteArrayOf(1) },
        usable: (ByteArray) -> Boolean = { true },
    ) = SenkoMascotCache(directory, { day }, { now }, { nextCheck }, { nextCheck = it }, events, image, usable)

    @After fun cleanUp() { directory.deleteRecursively() }

    @Test fun startsOnTheBundledCatWithoutTouchingTheNetwork() {
        assertNull(cache(events = { fail("must not fetch at launch"); emptyList() }).activeImage())
    }
    @Test fun savedArtAppearsOnlyInsideItsDates() = runBlocking {
        val cache = cache()
        cache.refresh()
        assertNull(cache.activeImage())
        for (inside in listOf("2026-12-20", "2026-12-26")) {
            day = LocalDate.parse(inside)
            assertEquals("christmas.png", cache.activeImage()?.name)
        }
        day = LocalDate.parse("2026-12-27")
        assertNull(cache.activeImage())
    }
    @Test fun savedArtWorksOfflineAfterRelaunch() = runBlocking {
        cache().refresh()
        day = LocalDate.parse("2026-12-21")
        assertNotNull(cache(events = { throw IOException() }, image = { throw IOException() }).activeImage())
    }
    @Test fun farFutureEventsAreNotDownloadedYet() = runBlocking {
        day = LocalDate.parse("2026-11-01")
        cache(image = { fail("too early"); null }).refresh()
    }
    @Test fun withdrawnEventIsForgotten() = runBlocking {
        day = LocalDate.parse("2026-12-21")
        cache().refresh()
        cache(events = { emptyList() }).refresh()
        assertNull(cache().activeImage())
        assertFalse(File(directory, "christmas.png").exists())
    }
    @Test fun failedOrInvalidDownloadsKeepTheBundledCatAndRetry() = runBlocking {
        day = LocalDate.parse("2026-12-21")
        val failed = listOf(cache(image = { null }), cache(image = { throw IOException() }), cache(usable = { false }))
        failed.forEach {
            it.refresh()
            assertNull(it.activeImage())
            assertEquals(now + SenkoMascotCache.RETRY_INTERVAL_MILLIS, nextCheck)
            assertFalse(it.due)
        }
    }
    @Test fun aFailedListKeepsWhatIsSavedAndChecksAgain() = runBlocking {
        cache().refresh()
        day = LocalDate.parse("2026-12-21")
        val cache = cache(events = { throw IOException() })
        cache.refresh()
        assertNotNull(cache.activeImage())
        assertEquals(now + SenkoMascotCache.RETRY_INTERVAL_MILLIS, nextCheck)
    }
    @Test fun aFailedCheckWaitsForTheRetryDelay() = runBlocking {
        val cache = cache(events = { throw IOException() })
        cache.refresh()
        assertFalse(cache.due)
        now += SenkoMascotCache.RETRY_INTERVAL_MILLIS
        assertTrue(cache.due)
    }
    @Test fun aClockMovedBackDoesNotBlockChecks() = runBlocking {
        val cache = cache()
        cache.refresh()
        now -= 24 * 60 * 60 * 1000
        assertTrue(cache.due)
    }
    @Test fun cancellingStopsBeforeTheNextDownload() = runBlocking {
        day = LocalDate.parse("2026-12-21")
        var images = 0
        val job = launch(start = CoroutineStart.UNDISPATCHED) {
            cache(events = { coroutineContext[Job]?.cancel(); listOf(christmas) }, image = { images++; byteArrayOf(1) }).refresh()
        }
        job.join()
        assertEquals(0, images)
        assertEquals(0L, nextCheck)
        assertNull(cache().activeImage())
    }
    @Test fun checksAreThrottledUntilTheIntervalPasses() = runBlocking {
        val cache = cache()
        assertTrue(cache.due)
        cache.refresh()
        assertFalse(cache.due)
    }
    @Test fun imageNamesCannotLeaveTheCacheFolder() {
        assertFalse(christmas.copy(image = "../x.png").wellFormed)
        assertFalse(christmas.copy(starts = "soon").wellFormed)
        assertTrue(christmas.wellFormed)
    }
    @Test fun recognizesPngHeaders() {
        assertTrue(SenkoMascotCache.isPng(byteArrayOf(0x89.toByte(), 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0)))
        assertFalse(SenkoMascotCache.isPng("<html>".toByteArray()))
    }
}
