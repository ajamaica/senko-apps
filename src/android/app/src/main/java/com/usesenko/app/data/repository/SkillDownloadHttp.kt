package com.usesenko.app.data.repository

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.suspendCancellableCoroutine
import okhttp3.Call
import okhttp3.Callback
import okhttp3.HttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody
import okhttp3.ResponseBody.Companion.toResponseBody
import java.io.IOException

internal class SkillDownloadTooLarge(val limitBytes: Int = SkillArchiveReader.ARCHIVE_LIMIT) :
    IOException("Skill download is larger than the limit of $limitBytes bytes")

/** A fetch was about to go where a skill may not be fetched from; the message names no more than why. */
internal class SkillAddressRefused(reason: String) : IOException("Skill address refused: $reason")

/** HTTP policy for skill documents and siblings; responses remain inside the cancellable read. */
internal class SkillDownloadHttp(
    calls: Call.Factory,
    private val warn: (String) -> Unit = {},
    internal val limit: Int = SkillArchiveReader.ARCHIVE_LIMIT,
    /**
     * The most a skill's own document may weigh: 1 MiB. It is text a model reads; nothing near that size is usable.
     * Never more than [limit].
     */
    internal val documentLimit: Int = minOf(limit, DOCUMENT_LIMIT),
    /** The most a folder listing may weigh: 4 MiB, several times what a listing of a thousand files takes. */
    internal val listingLimit: Int = minOf(limit, LISTING_LIMIT),
    /** Asked before every request, the hops of a redirect included. */
    private val allows: (HttpUrl) -> Boolean = SkillAddressPolicy::allows,
    private val pause: suspend (Long) -> Unit = { delay(it) },
) {
    /**
     * The client, made never to follow a redirect by itself whatever it was built with: every hop is followed and
     * checked in [exchange], and every address it sends is checked again just before it goes out. Another kind of factory is used as it is; an answer it reached through a redirect it
     * took by itself is still refused.
     */
    private val calls: Call.Factory = (calls as? OkHttpClient)?.newBuilder()?.followRedirects(false)?.followSslRedirects(false)
        // The address actually sent is checked too, last before the wire: an interceptor that rewrites a request
        // (now or added later) cannot step around the check made on the address that was asked for.
        ?.addNetworkInterceptor { chain ->
            val sent = chain.request().url
            if (!allows(sent)) throw SkillAddressRefused(if (sent.isHttps) "host ${sent.host} is not allowed" else "not https")
            chain.proceed(chain.request())
        }?.build() ?: calls

    /** Initial skill documents use one request, without the sibling API headers or retries. */
    suspend fun document(url: String): String? {
        currentCoroutineContext().ensureActive()
        return try {
            exchange(Request.Builder().url(url).get().build()) { it.boundedString(documentLimit) }.value
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (tooLarge: SkillDownloadTooLarge) {
            // Not a network failure: the caller tells the user why this skill was refused.
            throw tooLarge
        } catch (refused: SkillAddressRefused) {
            throw refused
        } catch (error: Exception) {
            warn("httpGetString failed ${shownUrl(url)}: ${error.message}")
            null
        }
    }

    suspend fun contents(url: String, failure: (String) -> Unit): String? =
        fetch(url, listing = true, failure = failure) { it.boundedString(listingLimit) }

    suspend fun bytes(url: String): ByteArray? =
        fetch(url, listing = false, failure = {}) { it.boundedBytes(limit) }

    /**
     * The body, read only as far as [limit]: refused by its declared length when that is already too much, and cut
     * off with the same refusal as soon as more than [limit] bytes have arrived. The whole body is never buffered
     * first.
     */
    private fun ResponseBody.boundedBytes(limit: Int): ByteArray {
        if (contentLength() > limit) throw SkillDownloadTooLarge(limit)
        val source = source()
        val received = okio.Buffer()
        while (true) {
            if (source.read(received, minOf(8192L, limit - received.size + 1)) == -1L) break
            if (received.size > limit) throw SkillDownloadTooLarge(limit)
        }
        return received.readByteArray()
    }

    /** The bounded body as text, decoded as the response declares (and as its byte-order mark says). */
    private fun ResponseBody.boundedString(limit: Int): String = boundedBytes(limit).toResponseBody(contentType()).string()

    private suspend fun <T> fetch(
        url: String,
        listing: Boolean,
        failure: (String) -> Unit,
        read: (ResponseBody) -> T,
    ): T? {
        var reason = "GitHub contents API unavailable"
        for (attempt in 1..2) {
            currentCoroutineContext().ensureActive()
            try {
                val request = Request.Builder().url(url).apply {
                    if (listing) header("Accept", "application/vnd.github.v3+json")
                }.build()
                val result = exchange(request, read)
                if (result.status in 200..299) {
                    if (result.value != null || !listing) return result.value
                    reason = "GitHub contents API returned empty body"
                } else {
                    val retryable = result.status == 403 || result.status == 429 || result.status in 500..599
                    val hint = if (result.status == 403) " (likely anonymous rate limit — wait an hour or sign in)" else ""
                    reason = "GitHub contents API HTTP ${result.status}$hint for ${shownUrl(url)}"
                    if (!retryable) {
                        warn(if (listing) "[siblings] non-retryable $reason"
                            else "[siblings] HTTP ${result.status} non-retryable for ${shownUrl(url)}")
                        if (listing) failure(reason)
                        return null
                    }
                    if (!listing) warn("[siblings] HTTP ${result.status} on ${shownUrl(url)} (attempt $attempt)")
                }
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (refused: SkillAddressRefused) {
                // Asking again would only be refused again.
                reason = refused.message.orEmpty()
                warn("[siblings] $reason")
                if (listing) failure(reason)
                return null
            } catch (tooLarge: SkillDownloadTooLarge) {
                // Asking again would only download the same oversized body.
                reason = "Download is larger than ${tooLarge.limitBytes} bytes for ${shownUrl(url)}"
                warn("[siblings] $reason")
                if (listing) failure(reason)
                return null
            } catch (error: Exception) {
                reason = "GitHub contents API ${error.javaClass.simpleName}: ${error.message ?: "unknown"} for ${shownUrl(url)}"
                if (!listing) warn("[siblings] ${error.javaClass.simpleName}: ${error.message} for ${shownUrl(url)} (attempt $attempt)")
            }
            if (attempt == 1) {
                if (listing) warn("[siblings] retrying after transient failure: $reason")
                pause(1500)
            }
        }
        if (listing) {
            warn("[siblings] both attempts failed: $reason")
            failure(reason)
        }
        return null
    }

    private data class Exchange<T>(val status: Int, val value: T?)

    /** The answer of one request, or where it redirects to. */
    private class Step<T>(val exchange: Exchange<T>?, val redirect: HttpUrl?)

    /**
     * One fetch, its redirects followed here and not by the client, so that every hop is checked before it is made:
     * an address the policy does not allow is never asked for, and the fetch fails with [SkillAddressRefused].
     */
    private suspend fun <T> exchange(first: Request, read: (ResponseBody) -> T): Exchange<T> {
        var request = first
        repeat(MAX_HOPS + 1) {
            if (!allows(request.url)) {
                throw SkillAddressRefused(if (request.url.isHttps) "host ${request.url.host} is not allowed" else "not https")
            }
            val step = step(request, read)
            step.exchange?.let { return it }
            request = request.newBuilder().url(step.redirect!!).build()
        }
        throw SkillAddressRefused("too many redirects")
    }

    private suspend fun <T> step(request: Request, read: (ResponseBody) -> T): Step<T> =
        suspendCancellableCoroutine { continuation ->
            val call = calls.newCall(request)
            continuation.invokeOnCancellation { call.cancel() }
            call.enqueue(object : Callback {
                override fun onFailure(call: Call, e: IOException) {
                    continuation.resumeWith(Result.failure(e))
                }

                override fun onResponse(call: Call, response: Response) {
                    val result = runCatching {
                        response.use {
                            // Every address the client asked for this one checked request, in order. The first is the checked
                            // request as the client sent it: for the client made here that is `request.url` itself; a
                            // factory that routes requests (a test's stub) may send it elsewhere, so the hops are compared
                            // with what was sent. Any other address is a redirect the client took by itself, unchecked;
                            // the same address again is the client's own retry (a 408 or a 503), not a hop.
                            val hops = (generateSequence(it.priorResponse) { prior -> prior.priorResponse }.toList().asReversed() + it)
                                .map { answer -> answer.request.url }
                            val sent = hops.first()
                            if (hops.any { hop -> hop != sent }) throw SkillAddressRefused("an unchecked redirect")
                            val location = it.header("Location")?.takeIf { _ -> it.code in REDIRECTS }
                            if (location != null) {
                                // Resolved against the address that was asked for; what cannot be read is refused.
                                Step<T>(null, request.url.resolve(location) ?: throw SkillAddressRefused("an unreadable redirect"))
                            } else {
                                val body = if (continuation.isActive && it.isSuccessful) it.body?.let(read) else null
                                Step(Exchange(it.code, body), null)
                            }
                        }
                    }
                    continuation.resumeWith(result)
                }
            })
        }

    /** An address as a warning or a reason may carry it: a raw address can hold an access token in its query. */
    private fun shownUrl(url: String): String = com.usesenko.app.util.SecretRedaction.address(url)

    internal companion object {
        const val DOCUMENT_LIMIT = 1024 * 1024
        const val LISTING_LIMIT = 4 * 1024 * 1024
        const val MAX_HOPS = 5
        val REDIRECTS = setOf(301, 302, 303, 307, 308)
    }
}
