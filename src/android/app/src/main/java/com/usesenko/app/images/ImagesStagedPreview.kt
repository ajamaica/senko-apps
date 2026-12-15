package com.usesenko.app.images

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch
import kotlin.coroutines.coroutineContext

/**
 * Throttles live (staged) previews: one render in flight, a newer request replaces the queued one.
 * Documents above [largeThreshold] pixels only render `final` requests so dragging stays cheap.
 * [cancel] drops the queue, the in-flight result and the frame shown, but a new render never starts until the cancelled
 * one has actually finished (the engine call cannot be interrupted). [T] is a Bitmap in the app.
 */
class ImagesStagedPreview<T : Any>(
    private val scope: CoroutineScope,
    private val render: suspend (String, Long) -> T,
    private val largeThreshold: Int = 12_000_000,
) {
    private val _image = MutableStateFlow<T?>(null)
    val image: StateFlow<T?> = _image

    private val lock = Any()
    private var queued: Pair<String, Long>? = null
    /** The live worker; only the worker that is still current may clear it. */
    private var current: Job? = null
    private var generation = 0

    fun request(stepsJson: String, revision: Long, pixels: Int, final: Boolean) {
        if (pixels > largeThreshold && !final) return
        synchronized(lock) {
            queued = stepsJson to revision
            if (current != null) return
            val job = scope.launch(start = CoroutineStart.LAZY) { drain() }
            current = job
            job.invokeOnCompletion { synchronized(lock) { if (current === job) current = null } }
            job.start()
        }
    }

    /** True when no worker is running (a later [request] starts a new one). */
    internal val isIdle: Boolean get() = synchronized(lock) { current == null }

    private suspend fun drain() {
        try {
            while (true) {
                val (next, token) = synchronized(lock) {
                    val q = queued
                    if (q == null) { current = null; return }
                    queued = null
                    q to generation
                }
                val out = try {
                    render(next.first, next.second)
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    null
                }
                if (out != null) synchronized(lock) { if (token == generation) _image.value = out }
            }
        } finally {
            // Only a dying worker that is still current may clear the slot (a successor may already own it).
            val me = coroutineContext[Job]
            synchronized(lock) { if (current === me) current = null }
        }
    }

    /** Drops the queue, the in-flight result and the frame shown (the canvas goes back to the live image). */
    fun cancel() {
        synchronized(lock) {
            generation++
            queued = null
            _image.value = null
        }
    }
}
