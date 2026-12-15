package com.usesenko.app.data.repository

import com.usesenko.app.data.model.*
import kotlinx.coroutines.*
import kotlin.coroutines.CoroutineContext
import org.junit.After
import org.junit.Assert.*
import org.junit.Test
import java.time.Instant
import java.util.TimeZone

class ProviderRefreshScheduleTest {
    private class Queue : CoroutineDispatcher() {
        val tasks = ArrayDeque<Runnable>()
        override fun dispatch(context: CoroutineContext, block: Runnable) { tasks.addLast(block) }
        fun drain() { while(tasks.isNotEmpty()) tasks.removeFirst().run() }
        fun next() { tasks.removeFirst().run() }
    }
    private val scopes = mutableListOf<CoroutineScope>()
    @After fun clean() { scopes.forEach { it.cancel() } }
    private fun instance(id: String, enabled: Boolean = true) = ProviderInstance(id, id, ProviderType.openAI, ProviderCredential.apiKey, isEnabled = enabled)
    private inner class Harness {
        var last = 0L
        var now = Instant.parse("2026-10-20T12:00:00Z").toEpochMilli()
        var config = ProviderConfig(instances = mutableListOf(instance("a"), instance("b")))
        var onLoad: suspend () -> Unit = {}
        var onRefresh: suspend (ProviderInstance) -> Unit = {}
        var recordFailure: Exception? = null
        val events = mutableListOf<String>()
        val errors = mutableListOf<Throwable>()
        val handled = mutableListOf<Pair<String, Exception>>()
        val queue = Queue()
        val parent = Job()
        val scope = CoroutineScope(parent + queue + CoroutineExceptionHandler { _, error -> errors += error }).also(scopes::add)
        val scheduler = ProviderRefreshSchedule(
            lastRun = { events += "last"; last }, recordRun = { events += "record:$it"; recordFailure?.let { throw it }; last = it },
            loaded = { events += "load"; onLoad() }, snapshot = { events += "snapshot"; config },
            refresh = { events += "refresh:${it.id}"; onRefresh(it) }, clock = { events += "clock"; now },
            info = { events += "info:$it" }, failure = { instance, error -> handled += instance.id to error })
        fun schedule(scope: CoroutineScope = this.scope) = scheduler.schedule(scope)
        fun custom(id: String) { config.modelEntries += ModelEntry(id, LLMModel("m", "M", "V"), isCustom = true) }
        fun freshScope(): CoroutineScope = CoroutineScope(Job() + queue + CoroutineExceptionHandler { _, e -> errors += e }).also(scopes::add)
    }

    @Test fun sameDaySkipsBeforeLaunchingOrReadingConfig() {
        val h = Harness(); h.last = h.now; h.schedule()
        assertTrue(h.queue.tasks.isEmpty()); assertFalse(h.events.contains("load")); assertFalse(h.events.contains("snapshot"))
    }
    @Test fun zeroTimestampSchedulesAndWaitsForConfiguration() {
        val h = Harness(); val loaded = CompletableDeferred<Unit>(); h.onLoad = { loaded.await() }
        h.schedule(); h.queue.drain(); assertEquals(0, h.last)
        assertFalse(h.events.contains("snapshot")); loaded.complete(Unit); h.queue.drain()
        assertEquals(h.now, h.last); assertEquals(listOf("refresh:a", "refresh:b"), h.events.filter { it.startsWith("refresh:") })
    }
    @Test fun noEnabledProvidersDoesNotRecordTheDay() {
        val h = Harness(); h.config.instances.forEach { it.isEnabled = false }; h.schedule(); h.queue.drain()
        assertEquals(0, h.last); assertFalse(h.events.any { it.startsWith("refresh:") })
    }
    @Test fun disabledInstancesAreExcludedAndCustomEntriesAreSkipped() {
        val h = Harness(); h.config.instances += instance("c", false); h.custom("a")
        h.schedule(); h.queue.drain(); assertEquals(h.now, h.last)
        assertEquals(listOf("refresh:b"), h.events.filter { it.startsWith("refresh:") })
    }
    @Test fun allCustomInstancesStillRecordTheDay() {
        val h = Harness(); h.custom("a"); h.custom("b"); h.schedule(); h.queue.drain()
        assertEquals(h.now, h.last); assertFalse(h.events.any { it.startsWith("refresh:") })
    }
    @Test fun customEntryCheckUsesTheSnapshotWhenEachChildRuns() {
        val h = Harness(); h.schedule(); h.queue.next(); h.custom("a"); h.queue.drain()
        assertEquals(listOf("refresh:b"), h.events.filter { it.startsWith("refresh:") })
    }
    @Test fun recordsInvocationTimeBeforeAnyProviderStarts() {
        val h = Harness(); val original = h.now; h.schedule(); h.now += 86_400_000; h.queue.drain()
        assertEquals(original, h.last)
        assertTrue(h.events.indexOf("record:$original") < h.events.indexOf("refresh:a"))
    }
    @Test fun overlappingCallsBeforeLoadStartProduceOneBatch() {
        val h = Harness(); repeat(20) { h.schedule() }; h.queue.drain()
        assertEquals(1, h.events.count { it == "load" }); assertEquals(1, h.events.count { it == "refresh:a" })
    }
    @Test fun overlappingCallsWhileWaitingForLoadProduceOneBatch() {
        val h = Harness(); val loaded = CompletableDeferred<Unit>(); h.onLoad = { loaded.await() }
        h.schedule(); h.queue.drain(); repeat(10) { h.schedule() }; h.queue.drain()
        loaded.complete(Unit); h.queue.drain()
        assertEquals(1, h.events.count { it == "load" }); assertEquals(1, h.events.count { it == "refresh:a" })
    }
    @Test fun providerFailureIsReportedWithoutCancellingSiblingOrCaller() {
        val h = Harness(); val error = IllegalStateException("a failed")
        h.onRefresh = { if(it.id == "a") throw error }
        h.schedule(); h.queue.drain()
        assertTrue(h.events.contains("refresh:b")); assertTrue(h.parent.isActive)
        assertEquals(listOf("a" to error), h.handled); assertTrue(h.errors.isEmpty())
    }
    @Test fun providerCancellationIsNotReportedAsAnOrdinaryFailure() {
        val h = Harness(); h.onRefresh = { if(it.id == "a") throw CancellationException("stop a") }
        h.schedule(); h.queue.drain()
        assertTrue(h.events.contains("refresh:b")); assertTrue(h.parent.isActive); assertTrue(h.handled.isEmpty())
    }
    @Test fun callerCancellationStopsWaitingWithoutRecordingAndReleasesReservation() {
        val h = Harness(); val loaded = CompletableDeferred<Unit>(); h.onLoad = { loaded.await() }
        h.schedule(); h.queue.drain(); h.parent.cancel(); h.queue.drain(); assertEquals(0, h.last)
        h.onLoad = {}; h.schedule(h.freshScope()); h.queue.drain(); assertTrue(h.events.contains("refresh:a"))
    }
    @Test fun alreadyCancelledScopeDoesNotKeepReservation() {
        val h = Harness(); h.parent.cancel(); h.schedule(); h.queue.drain()
        h.schedule(h.freshScope()); h.queue.drain(); assertTrue(h.events.contains("refresh:a"))
    }
    @Test fun callerCancellationStopsAllActiveProviderJobs() {
        val h = Harness(); val gate = CompletableDeferred<Unit>(); val finished = mutableListOf<String>()
        h.onRefresh = { try { gate.await() } finally { finished += it.id } }
        h.schedule(); h.queue.drain(); h.parent.cancel(); h.queue.drain()
        assertEquals(setOf("a", "b"), finished.toSet()); assertTrue(h.handled.isEmpty())
    }
    @Test fun noEnabledProvidersReleasesReservationForALaterCall() {
        val h = Harness(); h.config.instances.clear(); h.schedule(); h.queue.drain()
        h.config.instances += instance("later"); h.schedule(); h.queue.drain()
        assertTrue(h.events.contains("refresh:later"))
    }
    @Test fun loadingFailureReleasesReservationAndPropagates() {
        val h = Harness(); val error = IllegalStateException("load"); h.onLoad = { throw error }
        h.schedule(); h.queue.drain(); assertEquals(listOf(error), h.errors); assertEquals(0, h.last)
        h.onLoad = {}; h.schedule(h.freshScope()); h.queue.drain(); assertTrue(h.events.contains("refresh:a"))
    }
    @Test fun persistenceFailureStartsNoProvidersAndAllowsRetryInAnotherScope() {
        val h = Harness(); val error = IllegalStateException("write"); h.recordFailure = error
        h.schedule(); h.queue.drain(); assertEquals(listOf(error), h.errors)
        assertFalse(h.events.any { it.startsWith("refresh:") }); h.recordFailure = null
        h.schedule(h.freshScope()); h.queue.drain(); assertTrue(h.events.contains("refresh:a"))
    }
    @Test fun runningBatchDoesNotOverlapTheNextDayAndCanRunAfterCompletion() {
        val h = Harness(); val gate = CompletableDeferred<Unit>(); h.onRefresh = { gate.await() }
        h.schedule(); h.queue.drain(); h.now += 86_400_000; h.schedule(); h.queue.drain()
        assertEquals(1, h.events.count { it == "refresh:a" })
        gate.complete(Unit); h.queue.drain(); h.schedule(); h.queue.drain()
        assertEquals(2, h.events.count { it == "refresh:a" })
    }
    @Test fun localCalendarComparisonHandlesMidnightYearAndDstBoundaries() {
        fun same(a: String, b: String, zone: String) = ProviderRefreshSchedule.sameDay(
            Instant.parse(a).toEpochMilli(), Instant.parse(b).toEpochMilli(), TimeZone.getTimeZone(zone))
        assertFalse(same("2025-12-31T23:59:59Z", "2026-01-01T00:00:00Z", "UTC"))
        assertFalse(same("2026-10-20T01:00:00Z", "2026-10-21T01:00:00Z", "Pacific/Honolulu"))
        assertTrue(same("2026-11-01T08:30:00Z", "2026-11-01T09:30:00Z", "America/Los_Angeles"))
        assertTrue(same("2026-10-20T23:30:00Z", "2026-10-21T00:30:00Z", "America/Los_Angeles"))
        assertFalse(same("2026-10-20T23:30:00Z", "2026-10-21T00:30:00Z", "UTC"))
    }
}
