package com.usesenko.app.scheduled

import com.usesenko.app.testing.MemoryPreferences
import java.util.concurrent.CyclicBarrier
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import org.junit.Assert.*
import org.junit.Test

class ScheduledTaskStoreConcurrencyTest {
    private fun task(id: String) = ScheduledTask(id, id, 10, 0, ScheduledRepeatMode.DAILY, prompt = "Run")

    @Test fun concurrentWritersInDifferentStoreInstancesRetainBothTasks() {
        val prefs = MemoryPreferences()
        val first = ScheduledTaskStore(prefs)
        val second = ScheduledTaskStore(prefs)
        val reads = AtomicInteger()
        val barrier = CyclicBarrier(2)
        prefs.afterStringRead = {
            if (reads.incrementAndGet() <= 2) runCatching { barrier.await(300, TimeUnit.MILLISECONDS) }
        }
        val executor = Executors.newFixedThreadPool(2)
        try {
            val a = executor.submit { first.upsert(task("a")) }
            val b = executor.submit { second.upsert(task("b")) }
            a.get(2, TimeUnit.SECONDS)
            b.get(2, TimeUnit.SECONDS)
            prefs.afterStringRead = null
            assertEquals(setOf("a", "b"), first.all().map { it.id }.toSet())
        } finally { executor.shutdownNow() }
    }

    @Test fun rowTransformsPreserveIndependentSettingsAndRunMetadata() {
        val prefs = MemoryPreferences()
        val first = ScheduledTaskStore(prefs)
        val second = ScheduledTaskStore(prefs)
        first.upsert(task("a"))
        val start = CyclicBarrier(2)
        val executor = Executors.newFixedThreadPool(2)
        try {
            val a = executor.submit { start.await(); first.update("a") { it.copy(enabled = false) } }
            val b = executor.submit { start.await(); second.update("a") { it.copy(lastFiredAt = 123L, runHistory = listOf(ScheduledRun(123, "session", "done", true))) } }
            a.get(2, TimeUnit.SECONDS)
            b.get(2, TimeUnit.SECONDS)
            val saved = first.get("a")!!
            assertFalse(saved.enabled)
            assertEquals(123L, saved.lastFiredAt)
            assertEquals("session", saved.runHistory.single().sessionId)
        } finally { executor.shutdownNow() }
    }
}
