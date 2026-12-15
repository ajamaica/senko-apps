package com.usesenko.app.ui.chat

import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.viewmodel.CreationExtras
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference
import kotlin.concurrent.thread

/** What the store's monitor must cover, and what must stay outside it. */
class ChatViewModelStoreLockTest {

    private fun id(tag: String) = "$tag-${UUID.randomUUID()}"

    /** Runs [call] on another thread while this test owns the monitor, and proves it had to wait. */
    private fun assertWaitsForMonitor(call: () -> Unit) {
        val finished = CountDownLatch(1)
        lateinit var caller: Thread
        synchronized(ChatViewModelStore) {
            caller = thread {
                call()
                finished.countDown()
            }
            val deadline = System.currentTimeMillis() + 5_000
            while (caller.state != Thread.State.BLOCKED && System.currentTimeMillis() < deadline) Thread.sleep(5)
            assertEquals(Thread.State.BLOCKED, caller.state)
            assertEquals(1L, finished.count)
        }
        assertTrue(finished.await(5, TimeUnit.SECONDS))
    }

    @Test
    fun `reading the active session waits for the monitor`() {
        assertWaitsForMonitor { ChatViewModelStore.activeSessionId }
    }

    @Test
    fun `resolving an id waits for the monitor`() {
        assertWaitsForMonitor { ChatViewModelStore.resolvePersistedId(id("s")) }
    }

    @Test
    fun `clearing the active session waits for the monitor`() {
        assertWaitsForMonitor { ChatViewModelStore.clearActiveSession(id("gone")) }
    }

    @Test
    fun `stash and claim wait for the monitor`() {
        val target = id("t")
        assertWaitsForMonitor {
            ChatViewModelStore.stashPendingTransfer(ChatViewModelStore.PendingTransfer("x", emptyList(), target))
        }
        assertWaitsForMonitor { ChatViewModelStore.consumePendingTransfer(target) }
    }

    @Test
    fun `only one of many readers claims a stash`() {
        val target = id("t")
        ChatViewModelStore.stashPendingTransfer(ChatViewModelStore.PendingTransfer("x", emptyList(), target))
        val claims = AtomicInteger()
        val start = CountDownLatch(1)
        val pool = Executors.newFixedThreadPool(8)
        repeat(8) {
            pool.execute {
                start.await()
                if (ChatViewModelStore.consumePendingTransfer(target) != null) claims.incrementAndGet()
            }
        }
        start.countDown()
        pool.shutdown()
        assertTrue(pool.awaitTermination(5, TimeUnit.SECONDS))
        assertEquals(1, claims.get())
    }

    private class ProbeViewModel(private val onClearedProbe: () -> Unit) : ViewModel() {
        override fun onCleared() = onClearedProbe()
    }

    private fun installProbe(sessionId: String, probe: () -> Unit) {
        val factory = object : ViewModelProvider.Factory {
            @Suppress("UNCHECKED_CAST")
            override fun <T : ViewModel> create(modelClass: Class<T>, extras: CreationExtras): T =
                ProbeViewModel(probe) as T
        }
        ViewModelProvider.create(ChatViewModelStore.ownerFor(sessionId).viewModelStore, factory)[ProbeViewModel::class]
    }

    @Test
    fun `release clears the view model outside the monitor`() {
        val session = id("s")
        val heldDuringClear = AtomicReference<Boolean>()
        installProbe(session) { heldDuringClear.set(Thread.holdsLock(ChatViewModelStore)) }
        ChatViewModelStore.release(session)
        assertEquals(false, heldDuringClear.get())
    }

    @Test
    fun `another thread can use the store while a view model clears`() {
        val session = id("s")
        val other = id("o")
        val otherFinished = CountDownLatch(1)
        installProbe(session) {
            thread {
                ChatViewModelStore.ownerFor(other)
                otherFinished.countDown()
            }
            assertTrue(otherFinished.await(5, TimeUnit.SECONDS))
        }
        ChatViewModelStore.release(session)
        assertEquals(0L, otherFinished.count)
    }

    @Test
    fun `the store is evicted before its view model clears`() {
        val session = id("s")
        val old = ChatViewModelStore.ownerFor(session).viewModelStore
        val duringClear = AtomicReference<Any>()
        installProbe(session) { duringClear.set(ChatViewModelStore.ownerFor(session).viewModelStore) }
        ChatViewModelStore.release(session)
        assertNotSame(old, duringClear.get())
    }

    @Test
    fun `an old screen leaving keeps the new screen active`() {
        val old = id("old")
        val new = id("new")
        ChatViewModelStore.setActiveSession(old)
        ChatViewModelStore.setActiveSession(new)
        ChatViewModelStore.clearActiveSession(old)
        assertEquals(new, ChatViewModelStore.activeSessionId)
        ChatViewModelStore.clearActiveSession(new)
        assertNull(ChatViewModelStore.activeSessionId)
    }

    @Test
    fun `a draft route leaving clears the session it promoted to`() {
        val draft = "__new__${UUID.randomUUID()}"
        val real = id("real")
        ChatViewModelStore.setActiveSession(draft)
        ChatViewModelStore.rename(draft, real)
        assertEquals(real, ChatViewModelStore.activeSessionId)
        ChatViewModelStore.clearActiveSession(draft)
        assertNull(ChatViewModelStore.activeSessionId)
    }

    @Test
    fun `a draft route leaving keeps a persisted route that took over`() {
        val draft = "__new__${UUID.randomUUID()}"
        val real = id("real")
        ChatViewModelStore.setActiveSession(draft)
        ChatViewModelStore.rename(draft, real)
        ChatViewModelStore.setActiveSession(real)
        ChatViewModelStore.clearActiveSession(draft)
        assertEquals(real, ChatViewModelStore.activeSessionId)
        ChatViewModelStore.clearActiveSession(real)
        assertNull(ChatViewModelStore.activeSessionId)
    }
}
