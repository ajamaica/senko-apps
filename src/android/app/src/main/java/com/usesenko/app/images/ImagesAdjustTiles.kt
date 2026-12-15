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
 * Adjust's look tiles: the selected layer with each look applied (Warm, Cool, Mono; None is the plain layer thumbnail),
 * read through the engine's layer preview (action 25) at [PIXEL_SIZE]. Keyed by (layer, revision): a tile shows the look on
 * the committed layer, so pending dial values never re-read it. One read at a time, the looks in order. No read starts
 * while `blocked` (a canvas gesture or a dial drag): the request is remembered and the next unblocked one starts it. A tile
 * is only ever returned for the layer it was read for. [render] runs in [scope] (a background dispatcher; the app's hops to
 * the native worker), never under this class's lock. [T] is an ImageBitmap in the app. iOS twin: ImagesAdjustTiles.
 */
class ImagesAdjustTiles<T : Any>(private val scope: CoroutineScope, private val render: suspend (layer: Long, look: ImagesAdjustLook, revision: Long) -> T) {
    companion object {
        /** The read's side in pixels: a 64 dp tile at 3x. */
        const val PIXEL_SIZE = 192
        /** The looks with a tile of their own, in reading order (None is the plain thumbnail). */
        val LOOKS = listOf(ImagesAdjustLook.WARM, ImagesAdjustLook.COOL, ImagesAdjustLook.MONO)
        /** No read while a canvas gesture or a dial drag is on. */
        fun blocked(gesture: Boolean, dragging: Boolean) = gesture || dragging
    }

    private data class Key(val layer: Long, val revision: Long)
    private class Entry<T>(val revision: Long, val image: T)

    private val lock = Any()
    /** The layer the cached tiles belong to; changing it drops them at once. */
    private var layer: Long? = null
    private val images = HashMap<ImagesAdjustLook, Entry<T>>()
    private var wanted: Key? = null
    private var holding = false
    /** Looks whose read failed at the wanted key (stale, a closed image): not retried until the key changes. */
    private val failed = HashSet<ImagesAdjustLook>()
    private var current: Job? = null
    private var generation = 0
    private val _shown = MutableStateFlow<Pair<Long?, Map<ImagesAdjustLook, T>>>(null to emptyMap())
    /** The layer the tiles show and its tiles (observable). */
    val shown: StateFlow<Pair<Long?, Map<ImagesAdjustLook, T>>> = _shown

    /** No read running. */
    val isIdle: Boolean get() = synchronized(lock) { current == null }

    /**
     * The look's tile for [layer]: null for None, for any other layer, or before its first read lands. While a new revision
     * reads, the layer's previous tile stays up.
     */
    fun tile(look: ImagesAdjustLook, layer: Long): T? {
        if (look == ImagesAdjustLook.NONE) return null
        val (shownLayer, tiles) = _shown.value
        return if (shownLayer == layer) tiles[look] else null
    }

    /**
     * Tiles for [layer] at [revision]. While [blocked] nothing starts (and a run stops after the read in flight); the request
     * is remembered, and the next unblocked request starts it.
     */
    fun request(layer: Long, revision: Long, blocked: Boolean) {
        synchronized(lock) {
            val key = Key(layer, revision)
            if (key != wanted) failed.clear()
            wanted = key
            holding = blocked
            if (blocked) return
            switchLayerLocked()
            if (current != null || nextLocked() == null) return
            val job = scope.launch(start = CoroutineStart.LAZY) { drain() }
            current = job
            job.invokeOnCompletion { synchronized(lock) { if (current === job) current = null } }
            job.start()
        }
    }

    /** Another canvas (Smart Object contents, another image): its layer ids mean other layers, so nothing cached applies. */
    fun reset() {
        synchronized(lock) {
            generation++
            wanted = null
            failed.clear()
            layer = null
            images.clear()
            publishLocked()
        }
    }

    private suspend fun drain() {
        try {
            while (true) {
                val (look, key, token) = synchronized(lock) {
                    val next = if (holding) null else nextLocked()
                    if (next == null) { current = null; return }
                    Triple(next, checkNotNull(wanted), generation)
                }
                val image = try { render(key.layer, look, key.revision) } catch (e: CancellationException) { throw e } catch (e: Exception) { null }
                synchronized(lock) {
                    if (image == null) {
                        if (token == generation && wanted == key) failed += look
                    } else if (token == generation && layer == key.layer) {
                        // Another layer or canvas meanwhile: this read is not for what is shown now.
                        images[look] = Entry(key.revision, image)
                        publishLocked()
                    }
                    switchLayerLocked()
                }
            }
        } finally {
            val me = coroutineContext[Job]
            synchronized(lock) { if (current === me) current = null }
        }
    }

    /** The wanted layer replaces the shown one: the old layer's tiles go before anything else draws. */
    private fun switchLayerLocked() {
        val target = wanted ?: return
        if (target.layer == layer) return
        generation++
        layer = target.layer
        images.clear()
        publishLocked()
    }

    /** The next look due at the wanted key. */
    private fun nextLocked(): ImagesAdjustLook? {
        val target = wanted ?: return null
        if (target.layer != layer) return null
        return LOOKS.firstOrNull { images[it]?.revision != target.revision && it !in failed }
    }

    private fun publishLocked() { _shown.value = layer to images.mapValues { it.value.image } }
}
