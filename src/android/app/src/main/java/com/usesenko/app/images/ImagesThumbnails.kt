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
 * The Layers panel's per-layer thumbnails, cached by (layer, revision). Only the rows on screen ask ([request]), one
 * render runs at a time, and a newer request replaces the queue (the render already running finishes). A layer keeps
 * showing its last image until the new revision's lands, so an edit never blanks the list. [render] runs in [scope]
 * (a background dispatcher; the app's hops to the native worker), never under this class's lock. [T] is an ImageBitmap
 * in the app. iOS twin: ImagesThumbnails.
 */
class ImagesThumbnails<T : Any>(private val scope: CoroutineScope, private val render: suspend (layer: Long, revision: Long) -> T) {
    private class Entry<T>(val revision: Long, val image: T)

    private val lock = Any()
    private val entries = HashMap<Long, Entry<T>>()
    private val _images = MutableStateFlow<Map<Long, T>>(emptyMap())
    /** What each layer shows now (possibly an earlier revision's image while the new one renders). */
    val images: StateFlow<Map<Long, T>> = _images
    private var queue = ArrayDeque<Long>()
    private var queueRevision = 0L
    /** Ids [include]d at [queueRevision]: a [request] at that revision keeps them queued. */
    private val included = HashSet<Long>()
    /** The live worker; only the worker that is still current may clear it. */
    private var current: Job? = null
    private var generation = 0

    /** The layer's latest thumbnail. */
    fun thumbnail(id: Long): T? = _images.value[id]

    /** True when no render is running or queued. */
    val isIdle: Boolean get() = synchronized(lock) { current == null }

    /** Renders [ids] (the visible rows, top first) at [revision], skipping those already cached at it. */
    fun request(ids: List<Long>, revision: Long) {
        synchronized(lock) {
            if (revision != queueRevision) included.clear()
            queue = ArrayDeque((ids + included).distinct().filter { entries[it]?.revision != revision })
            queueRevision = revision
            startLocked()
        }
    }

    /**
     * Adds [id] at [revision] to what renders without replacing the rows' queue (the canvas bar's chip; iOS twin:
     * include(_:revision:)): a later [request] at the same revision keeps it. A newer revision starts a fresh queue.
     */
    fun include(id: Long, revision: Long) {
        synchronized(lock) {
            if (revision != queueRevision) { included.clear(); queue = ArrayDeque(); queueRevision = revision }
            included += id
            if (entries[id]?.revision == revision || id in queue) return
            queue.addFirst(id)
            startLocked()
        }
    }

    /** Starts the worker when there is work and none runs (called under [lock]). */
    private fun startLocked() {
        if (current != null || queue.isEmpty()) return
        val job = scope.launch(start = CoroutineStart.LAZY) { drain() }
        current = job
        job.invokeOnCompletion { synchronized(lock) { if (current === job) current = null } }
        job.start()
    }

    private suspend fun drain() {
        try {
            while (true) {
                val (id, revision, token) = synchronized(lock) {
                    val next = queue.removeFirstOrNull()
                    if (next == null) { current = null; return }
                    if (entries[next]?.revision == queueRevision) null else Triple(next, queueRevision, generation)
                } ?: continue
                val image = try { render(id, revision) } catch (e: CancellationException) { throw e } catch (e: Exception) { null }
                if (image != null) synchronized(lock) {
                    if (token == generation) {
                        entries[id] = Entry(revision, image)
                        _images.value = _images.value + (id to image)
                    }
                }
            }
        } finally {
            val me = coroutineContext[Job]
            synchronized(lock) { if (current === me) current = null }
        }
    }

    /** Forgets layers no longer in the document (deleted, merged): only [ids] keep their images. */
    fun retain(ids: Set<Long>) {
        synchronized(lock) {
            if (entries.keys.all { it in ids }) return
            entries.keys.retainAll(ids)
            _images.value = _images.value.filterKeys { it in ids }
        }
    }

    /** Another canvas (Smart Object contents, another image): its layer ids mean other layers, so nothing cached applies. */
    fun reset() {
        synchronized(lock) {
            generation++
            queue = ArrayDeque()
            included.clear()
            entries.clear()
            _images.value = emptyMap()
        }
    }
}
