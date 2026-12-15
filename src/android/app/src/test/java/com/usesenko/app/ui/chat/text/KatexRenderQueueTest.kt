package com.usesenko.app.ui.chat.text

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.async
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class KatexRenderQueueTest {
    private val timeout = 4_000L

    private class FakePage(val ready: CompletableDeferred<Unit> = CompletableDeferred(Unit)) : KatexRenderQueue.Page<String> {
        val calls = ArrayList<String>()
        var listener: ((Int, Int, String) -> Unit)? = null
        var closed = false
        var evaluateFailure: Throwable? = null
        var captured: String? = "image"

        fun reply(width: Int = 10, height: Int = 10, error: String = "") = listener?.invoke(width, height, error)

        override suspend fun awaitReady() = ready.await()

        override suspend fun evaluate(call: String, onReply: (Int, Int, String) -> Unit) {
            evaluateFailure?.let { throw it }
            calls += call
            listener = onReply
        }

        override fun stopListening() {
            listener = null
        }

        override suspend fun capture(widthCss: Int, heightCss: Int): String? = captured?.let { "$it:${widthCss}x$heightCss" }

        override suspend fun close() {
            closed = true
        }
    }

    private val cache = HashMap<String, String>()
    private val queue = KatexRenderQueue<String>(timeout, { cache[it] }, { key, value -> cache[key] = value })

    private fun CoroutineScope.request(key: String, page: FakePage) =
        async(start = CoroutineStart.UNDISPATCHED) { queue.render(key, "call:$key") { page } }

    @Test
    fun `a reply becomes a cached result`() = runTest {
        val page = FakePage()
        val result = request("x", page)
        page.reply(20, 30)
        assertEquals("image:20x30", result.await())
        assertEquals("image:20x30", cache["x"])
        assertEquals(listOf("call:x"), page.calls)
    }

    @Test
    fun `requests wait their turn and a duplicate reuses the first result`() = runTest {
        val page = FakePage()
        val first = request("x", page)
        val second = request("x", page)
        runCurrent()
        assertEquals("only one call in flight", 1, page.calls.size)
        page.reply()
        assertEquals(first.await(), second.await())
        assertEquals(1, page.calls.size)
    }

    @Test
    fun `a timeout returns null and closes the page`() = runTest {
        val stale = FakePage()
        val result = request("x", stale)
        advanceTimeBy(timeout + 1)
        assertNull(result.await())
        assertTrue(stale.closed)
        assertNull("nothing listens to the old page", stale.listener)
    }

    @Test
    fun `a late reply from a timed out page cannot answer the next request`() = runTest {
        val stale = FakePage()
        val lateReply = stale.let { page ->
            val first = request("x", page)
            runCurrent()
            val slot = page.listener!!
            advanceTimeBy(timeout + 1)
            first.await()
            slot
        }
        val fresh = FakePage()
        val second = request("y", fresh)
        runCurrent()
        lateReply(99, 99, "")
        fresh.reply(5, 6)
        assertEquals("image:5x6", second.await())
        assertEquals(setOf("y"), cache.keys)
    }

    @Test
    fun `a cancelled caller keeps the exchange and its result lands in the cache`() = runTest {
        val page = FakePage()
        val cancelled = request("x", page)
        runCurrent()
        cancelled.cancel()
        runCurrent()
        val next = request("y", page)
        runCurrent()
        assertEquals("next request waits for the reply", 1, page.calls.size)

        page.reply(1, 2)
        runCurrent()
        assertEquals("image:1x2", cache["x"])
        assertEquals(2, page.calls.size)
        page.reply(3, 4)
        assertEquals("image:3x4", next.await())
    }

    @Test
    fun `a caller cancelled while queued never evaluates`() = runTest {
        val page = FakePage()
        val first = request("x", page)
        val queued = request("y", page)
        runCurrent()
        queued.cancel()
        page.reply()
        first.await()
        runCurrent()
        assertEquals(listOf("call:x"), page.calls)
    }

    @Test
    fun `a page that is not ready gives null and stays for the next request`() = runTest {
        val ready = CompletableDeferred<Unit>()
        val page = FakePage(ready)
        var opened = 0
        val open: suspend () -> KatexRenderQueue.Page<String> = { opened++; page }
        val result = async { queue.render("x", "call") { open() } }
        advanceTimeBy(timeout + 1)
        assertNull(result.await())
        assertFalse(page.closed)
        assertTrue(page.calls.isEmpty())

        ready.complete(Unit)
        val retry = async { queue.render("x", "call") { open() } }
        runCurrent()
        page.reply()
        assertEquals("image:10x10", retry.await())
        assertEquals(1, opened)
    }

    @Test
    fun `a page that cannot be built gives null, not a crash`() = runTest {
        assertNull(queue.render("x", "call") { throw IllegalStateException("WebView provider is updating") })
        assertNull(queue.render("x", "call") { throw UnsatisfiedLinkError("no provider") })
        assertNull(queue.render("x", "call") { null })
    }

    @Test(expected = CancellationException::class)
    fun `cancellation is not turned into a null result`() = runTest {
        queue.render("x", "call") { throw CancellationException("left") }
    }

    @Test
    fun `an unusable reply gives null, caches nothing and keeps the page`() = runTest {
        val page = FakePage()
        val result = request("x", page)
        page.reply(0, 0, "ParseError")
        assertNull(result.await())
        assertTrue(cache.isEmpty())
        assertFalse(page.closed)
    }

    @Test
    fun `a failed capture caches nothing`() = runTest {
        val page = FakePage().apply { captured = null }
        val result = request("x", page)
        page.reply()
        assertNull(result.await())
        assertTrue(cache.isEmpty())
    }

    @Test
    fun `a page that throws while evaluating is dropped`() = runTest {
        val page = FakePage().apply { evaluateFailure = IllegalStateException("destroyed") }
        assertNull(queue.render("x", "call") { page })
        assertTrue(page.closed)
        val next = FakePage()
        val result = request("y", next)
        next.reply()
        assertEquals("image:10x10", result.await())
    }

    @Test
    fun `release waits for the render in flight, and the next render opens a new page`() = runTest {
        val page = FakePage()
        val result = request("x", page)
        runCurrent()
        val release = launch { queue.release() }
        runCurrent()
        assertFalse("not destroyed under a running render", page.closed)
        page.reply()
        assertEquals("image:10x10", result.await())
        release.join()
        assertTrue(page.closed)

        val next = FakePage()
        val second = request("y", next)
        next.reply()
        assertEquals("image:10x10", second.await())
        assertFalse(next.closed)
    }

    @Test
    fun `a page opened after a release waits for its own load`() = runTest {
        val first = FakePage()
        val done = request("x", first)
        first.reply()
        done.await()
        queue.release()

        val loading = CompletableDeferred<Unit>()
        val second = FakePage(loading)
        val result = request("y", second)
        runCurrent()
        assertTrue("the old page's readiness does not carry over", second.calls.isEmpty())
        loading.complete(Unit)
        runCurrent()
        second.reply()
        assertEquals("image:10x10", result.await())
    }

    @Test
    fun `release with no page does nothing`() = runTest {
        queue.release()
    }
}
