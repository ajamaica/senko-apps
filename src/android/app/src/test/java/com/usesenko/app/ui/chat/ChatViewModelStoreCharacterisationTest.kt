package com.usesenko.app.ui.chat

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Test
import java.util.UUID

/**
 * Characterisation of the process-wide ChatViewModel cache: one
 * ViewModelStore per session, draft→persisted aliasing on first send, release
 * on delete, the active-session pointer and the one-shot "Move to…" stash.
 * Recorded on the pre-rewrite ChatViewModelStore.
 *
 * The store is a global object, so every test uses fresh ids.
 */
class ChatViewModelStoreCharacterisationTest {

    private fun id(tag: String) = "$tag-${UUID.randomUUID()}"
    private fun draft() = "__new__${UUID.randomUUID()}"

    @Test
    fun `the same session id always gets the same store`() {
        val s = id("s")
        assertSame(ChatViewModelStore.ownerFor(s).viewModelStore, ChatViewModelStore.ownerFor(s).viewModelStore)
        assertNotSame(ChatViewModelStore.ownerFor(s).viewModelStore, ChatViewModelStore.ownerFor(id("o")).viewModelStore)
    }

    @Test
    fun `rename moves the live store and keeps the draft key as an alias`() {
        val d = draft()
        val real = id("real")
        val store = ChatViewModelStore.ownerFor(d).viewModelStore
        ChatViewModelStore.rename(d, real)
        assertSame(store, ChatViewModelStore.ownerFor(real).viewModelStore)
        assertSame(store, ChatViewModelStore.ownerFor(d).viewModelStore)
        assertEquals(real, ChatViewModelStore.resolvePersistedId(d))
        assertEquals(real, ChatViewModelStore.resolvePersistedId(real))
    }

    @Test
    fun `rename without a store still records the alias`() {
        val d = draft()
        val real = id("real")
        ChatViewModelStore.rename(d, real)
        assertEquals(real, ChatViewModelStore.resolvePersistedId(d))
    }

    @Test
    fun `renaming to itself is a no-op`() {
        val s = id("s")
        val store = ChatViewModelStore.ownerFor(s).viewModelStore
        ChatViewModelStore.rename(s, s)
        assertSame(store, ChatViewModelStore.ownerFor(s).viewModelStore)
        assertEquals(s, ChatViewModelStore.resolvePersistedId(s))
    }

    @Test
    fun `an unknown id resolves to itself`() {
        val s = id("plain")
        assertEquals(s, ChatViewModelStore.resolvePersistedId(s))
    }

    @Test
    fun `release drops the store and every alias that points at it`() {
        val d = draft()
        val real = id("real")
        val store = ChatViewModelStore.ownerFor(d).viewModelStore
        ChatViewModelStore.rename(d, real)
        ChatViewModelStore.release(d)
        assertEquals(d, ChatViewModelStore.resolvePersistedId(d))
        assertNotSame(store, ChatViewModelStore.ownerFor(real).viewModelStore)
    }

    @Test
    fun `release by the persisted id also drops the draft alias`() {
        val d = draft()
        val real = id("real")
        ChatViewModelStore.ownerFor(d)
        ChatViewModelStore.rename(d, real)
        ChatViewModelStore.release(real)
        assertEquals(d, ChatViewModelStore.resolvePersistedId(d))
    }

    @Test
    fun `the active session resolves through aliases`() {
        val d = draft()
        val real = id("real")
        ChatViewModelStore.setActiveSession(d)
        assertEquals(d, ChatViewModelStore.activeSessionId)
        ChatViewModelStore.rename(d, real)
        assertEquals(real, ChatViewModelStore.activeSessionId)
        ChatViewModelStore.setActiveSession(null)
        assertNull(ChatViewModelStore.activeSessionId)
    }

    @Test
    fun `a stash is claimed only by its target, once`() {
        val target = id("t")
        ChatViewModelStore.stashPendingTransfer(ChatViewModelStore.PendingTransfer("hi", emptyList(), target))
        assertNull(ChatViewModelStore.consumePendingTransfer(id("other")))
        assertEquals("hi", ChatViewModelStore.consumePendingTransfer(target)?.inputText)
        assertNull(ChatViewModelStore.consumePendingTransfer(target))
    }

    @Test
    fun `a stash addressed to a draft is claimed through its alias`() {
        val d = draft()
        val real = id("real")
        ChatViewModelStore.rename(d, real)
        ChatViewModelStore.stashPendingTransfer(ChatViewModelStore.PendingTransfer("x", emptyList(), d))
        assertEquals("x", ChatViewModelStore.consumePendingTransfer(real)?.inputText)
    }

    @Test
    fun `a stash older than five minutes is dropped even for a non-target`() {
        val target = id("t")
        val old = System.currentTimeMillis() - 300_001L
        ChatViewModelStore.stashPendingTransfer(ChatViewModelStore.PendingTransfer("x", emptyList(), target, old))
        assertNull(ChatViewModelStore.consumePendingTransfer(id("other")))
        // The non-target read above already discarded it.
        assertNull(ChatViewModelStore.consumePendingTransfer(target))
    }

    @Test
    fun `a stash just inside five minutes is still delivered`() {
        val target = id("t")
        val recent = System.currentTimeMillis() - 299_000L
        ChatViewModelStore.stashPendingTransfer(ChatViewModelStore.PendingTransfer("x", emptyList(), target, recent))
        assertEquals("x", ChatViewModelStore.consumePendingTransfer(target)?.inputText)
    }

    @Test
    fun `a newer stash replaces an unclaimed one`() {
        val a = id("a")
        val b = id("b")
        ChatViewModelStore.stashPendingTransfer(ChatViewModelStore.PendingTransfer("first", emptyList(), a))
        ChatViewModelStore.stashPendingTransfer(ChatViewModelStore.PendingTransfer("second", emptyList(), b))
        assertNull(ChatViewModelStore.consumePendingTransfer(a))
        assertEquals("second", ChatViewModelStore.consumePendingTransfer(b)?.inputText)
    }
}
