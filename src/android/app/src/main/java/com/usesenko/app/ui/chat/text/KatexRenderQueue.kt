package com.usesenko.app.ui.chat.text

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/**
 * One render at a time through one page. A page has a single reply slot and a reply carries no request
 * id, so the queue owns the rules that keep a reply matched to its request: the exchange cannot be
 * cancelled halfway, it is bounded by [timeoutMs], and a page that missed its deadline is thrown away so
 * its late answer reaches nobody. The WebView is behind [Page]; `KatexWebViewPool` supplies it.
 */
internal class KatexRenderQueue<T : Any>(
    private val timeoutMs: Long,
    private val lookup: (String) -> T?,
    private val store: (String, T) -> Unit,
    private val log: (String) -> Unit = {},
) {

    /** The offscreen page. Every member may throw; the queue then gives up on the page. */
    interface Page<T> {
        suspend fun awaitReady()

        /** Starts [call]; [onReply] receives width, height and error. */
        suspend fun evaluate(call: String, onReply: (Int, Int, String) -> Unit)

        /** Stops delivering replies to the listener given to [evaluate]. */
        fun stopListening()

        suspend fun capture(widthCss: Int, heightCss: Int): T?

        suspend fun close()
    }

    private class Reply(val width: Int, val height: Int, val error: String)

    private val lock = Mutex()
    private var page: Page<T>? = null

    /** The result for [key], from [lookup] or a fresh render; null on any failure. */
    suspend fun render(key: String, call: String, open: suspend () -> Page<T>?): T? = lock.withLock {
        lookup(key)?.let { return@withLock it }
        try {
            val target = page ?: open()?.also { page = it } ?: return@withLock null
            if (withTimeoutOrNull(timeoutMs) { target.awaitReady() } == null) {
                log("page not ready after ${timeoutMs}ms")
                return@withLock null
            }
            // A caller cancelled from here on still finishes, so its answer cannot land on the next
            // request, and the work it paid for stays in the cache.
            withContext(NonCancellable) { exchange(target, key, call) }
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (failure: Throwable) {
            log("render failed: ${failure.message}")
            discardPage()
            null
        }
    }

    /** Closes the page once no render is using it; the next render opens a new one. */
    suspend fun release() = lock.withLock { discardPage() }

    private suspend fun exchange(target: Page<T>, key: String, call: String): T? {
        val reply = CompletableDeferred<Reply>()
        val answer = try {
            target.evaluate(call) { width, height, error -> reply.complete(Reply(width, height, error)) }
            withTimeoutOrNull(timeoutMs) { reply.await() }
        } finally {
            target.stopListening()
        }
        if (answer == null) {
            log("no reply within ${timeoutMs}ms for ${key.take(LOGGED_KEY_CHARS)}")
            discardPage()
            return null
        }
        if (!KatexRenderPolicy.isUsable(answer.width, answer.height, answer.error)) {
            log("unusable reply for ${key.take(LOGGED_KEY_CHARS)}: ${answer.error} ${answer.width}x${answer.height}")
            return null
        }
        return target.capture(answer.width, answer.height)?.also { store(key, it) }
    }

    private suspend fun discardPage() {
        val closing = page ?: return
        page = null
        // Also reached from a failed render whose caller is already cancelled: the view must still go.
        withContext(NonCancellable) {
            try {
                closing.close()
            } catch (failure: Throwable) {
                log("page close failed: ${failure.message}")
            }
        }
    }

    private companion object {
        const val LOGGED_KEY_CHARS = 48
    }
}
