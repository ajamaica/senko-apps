package com.usesenko.app.decks.ask

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.withContext

/**
 * A fake senko_image shared by JVM tests and debug-only instrumentation, never the release app: a 1×1 PNG.
 * [failure] throws instead; [gate] holds the picture until it completes, whatever happened to the request meanwhile (a
 * picture that finishes anyway). [requests] records (prompt, size, quality).
 */
class ScriptedSlidesImageGenerator(private val failure: String? = null, private val gate: CompletableDeferred<Unit>? = null) : SlidesImageGenerator {
    val requests = mutableListOf<Triple<String, String, String>>()

    override suspend fun generate(prompt: String, size: String, quality: String): ByteArray {
        requests += Triple(prompt, size, quality)
        gate?.let { withContext(NonCancellable) { it.await() } }
        failure?.let { throw IllegalStateException(it) }
        return PNG
    }

    companion object {
        /** A valid 1×1 PNG. */
        val PNG: ByteArray = java.util.Base64.getDecoder()
            .decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")
    }
}
