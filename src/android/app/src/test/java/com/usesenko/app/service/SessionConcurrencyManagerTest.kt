package com.usesenko.app.service

import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withTimeout
import org.junit.After
import org.junit.Assert.*
import org.junit.Test

@OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)
class SessionConcurrencyManagerTest {
    private val manager = SessionConcurrencyManager

    @After fun releaseAll() {
        manager.runningSessions.value.toList().forEach(manager::releaseSlot)
    }

    @Test fun releaseBeforeWaiterRegistrationStillGrantsAvailableSlot() = runBlocking {
        repeat(manager.MAX_CONCURRENT) { manager.acquireSlot("holder-$it") }
        val thread = AtomicReference<Thread>()
        val started = CountDownLatch(1)
        lateinit var waiter: kotlinx.coroutines.Deferred<Unit>
        synchronized(manager) {
            waiter = async(Dispatchers.Default) {
                thread.set(Thread.currentThread())
                started.countDown()
                manager.acquireSlot("waiting")
            }
            assertTrue(started.await(2, TimeUnit.SECONDS))
            val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(2)
            while (thread.get().state != Thread.State.BLOCKED && System.nanoTime() < deadline) Thread.yield()
            assertEquals(Thread.State.BLOCKED, thread.get().state)
            repeat(manager.MAX_CONCURRENT) { manager.releaseSlot("holder-$it") }
        }
        try {
            withTimeout(1000) { waiter.await() }
            assertEquals(setOf("waiting"), manager.runningSessions.value)
            assertTrue(manager.suspendedSessions.value.isEmpty())
        } finally { waiter.cancelAndJoin() }
    }

    @Test fun cancellationAfterHandoffReturnsUndeliveredSlot() = runTest {
        repeat(manager.MAX_CONCURRENT) { manager.acquireSlot("holder-$it") }
        val waiter = async { manager.acquireSlot("waiting") }
        runCurrent()
        assertTrue(manager.isSuspended("waiting"))
        manager.releaseSlot("holder-0")
        // The permit is reserved, but this dispatcher has not delivered it yet.
        waiter.cancel()
        runCurrent()
        waiter.join()
        repeat(manager.MAX_CONCURRENT - 1) { manager.releaseSlot("holder-${it + 1}") }
        assertTrue("cancelled handoff must not retain a permit", manager.runningSessions.value.isEmpty())
        assertTrue(manager.suspendedSessions.value.isEmpty())
    }
}
