package com.usesenko.app.videos

import android.content.ComponentCallbacks2
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.semantics.hideFromAccessibility
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import org.json.JSONObject
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/** One read of a clip's filmstrip (host op `clipFrames`): [count] tiles evenly over [duration] ticks of the sequence from
 *  [start], [height] device pixels tall. iOS twin: `VideoFilmstripRequest` (VideoFilmstrip.swift). */
data class VideoFilmstripRequest(val clip: Long, val start: Long, val duration: Long, val count: Int, val height: Int)

/** One tile placed in a filmstrip's window: [start] until [end] as fractions of its width, and the image it draws (the
 *  [batch]'s [index]th). */
data class VideoFilmstripTile(val start: Double, val end: Double, val batch: Int, val index: Int)

/** Filmstrips yield to playback: no read starts while the preview plays or prepares. */
object VideoFilmstripGate {
    fun allowed(playing: Boolean, preparing: Boolean): Boolean = !playing && !preparing
    /** The gate for playback's phase: closed while preparing, playing or stalled. */
    fun allowed(phase: VideoPlayback.Phase): Boolean = when (phase) {
        VideoPlayback.Phase.Playing, is VideoPlayback.Phase.Stalled -> allowed(playing = true, preparing = false)
        is VideoPlayback.Phase.Preparing -> allowed(playing = false, preparing = true)
        else -> allowed(playing = false, preparing = false)
    }
}

/** The filmstrip's bounds. */
object VideoFilmstrip {
    /** The adapter's bound on one strip. */
    const val MAX_TILES = 24
    /** The most tiles one read asks for, so Play or an edit never waits behind more than two tile decodes on the engine's
     *  worker. */
    const val BATCH_TILES = 2
    /** Decoded bitmaps kept, in bytes. */
    const val BUDGET = 48L shl 20
}

/** The tile height to read: the row's height (dp) up to the next bucket (48, 64 or 96 dp) in device pixels, within the
 *  adapter's 24…160. */
fun VideoTimelineMath.filmstripHeight(rowHeight: Float, density: Float): Int {
    val bucket = if (rowHeight <= 48f) 48f else if (rowHeight <= 64f) 64f else 96f
    return (bucket * max(1f, density)).roundToInt().coerceIn(24, 160)
}

/** A clip carries a text layer: a title, drawn flat. */
internal fun JSONObject.hasTextLayer(): Boolean = optJSONArray("effects").objects().any { it.optString("effect") == VideoTitleModel.TEXT_LAYER }

/**
 * The strip that covers [from] until [to] (ticks) of a clip [fullWidth] dp wide. Tiles are `rowHeight × aspect` wide (the
 * clip divided into whole tiles from its start, so a scroll keeps each tile where it was); when the window would need more
 * than 24, tiles are widened by whole multiples until it doesn't. Null for a clip under 8 dp wide, one outside the window,
 * a title, or one without a picture ([aspect] 0 or NaN). [density]: device pixels per dp, for the read's height.
 */
fun VideoTimelineMath.filmstripRequest(clip: JSONObject, fullWidth: Float, rowHeight: Float, aspect: Double, from: Long, to: Long,
                                       density: Float = 1f): VideoFilmstripRequest? {
    val start = clip.optLong("start"); val duration = max(0L, clip.optLong("end") - start)
    val lower = max(from, start); val upper = min(to, start + duration)
    if (duration <= 0 || fullWidth < 8f || rowHeight <= 0f || !aspect.isFinite() || aspect <= 0 || upper <= lower || clip.hasTextLayer()) return null
    val natural = max(1, (fullWidth / (rowHeight * aspect)).roundToInt())
    val span = duration.toDouble()
    fun range(total: Int): Pair<Int, Int> {
        val first = floor((lower - start) / span * total).toInt()
        val last = ceil((upper - start) / span * total).toInt()
        return max(0, first) to min(total, max(first + 1, last))
    }
    var widen = 1; var total = natural; var tiles = range(natural)
    while (tiles.second - tiles.first > VideoFilmstrip.MAX_TILES) {
        widen += 1
        total = max(1, natural / widen)
        tiles = range(total)
    }
    fun tick(index: Int): Long = if (index >= total) start + duration else start + floor(span * index / total).toLong()
    val first = tick(tiles.first)
    return VideoFilmstripRequest(clip.optLong("clip"), first, tick(tiles.second) - first, tiles.second - tiles.first, filmstripHeight(rowHeight, density))
}

/** [request] as consecutive reads of at most [VideoFilmstrip.BATCH_TILES] (2) tiles, each over its own tiles' share of the range. */
fun VideoTimelineMath.filmstripBatches(request: VideoFilmstripRequest): List<VideoFilmstripRequest> {
    if (request.count <= 0) return emptyList()
    fun tick(index: Int): Long = if (index >= request.count) request.start + request.duration
        else request.start + floor(request.duration.toDouble() * index / request.count).toLong()
    return (0 until request.count step VideoFilmstrip.BATCH_TILES).map { first ->
        val last = min(request.count, first + VideoFilmstrip.BATCH_TILES)
        VideoFilmstripRequest(request.clip, tick(first), tick(last) - tick(first), last - first, request.height)
    }
}

/** The tiles that draw [from] until [to] (sequence ticks) from the batches loaded so far ([loaded]: each batch's span and
 *  image count), placed through the clip's current [clock]: each batch's tiles evenly over the sequence range its source
 *  range maps to now, as fractions of the window. A moved, rippled or trimmed clip draws its earlier tiles at the same
 *  pictures. Later batches draw over earlier ones. */
fun VideoTimelineMath.filmstripTiles(loaded: List<Pair<VideoFilmstripSpan, Int>>, clock: VideoFilmstripClock, from: Long, to: Long): List<VideoFilmstripTile> {
    if (to <= from) return emptyList()
    val window = (to - from).toDouble()
    return loaded.flatMapIndexed { batch, (span, count) ->
        if (count <= 0) return@flatMapIndexed emptyList()
        val a = clock.sequence(span.from); val b = clock.sequence(span.to)
        val step = (b - a) / count
        if (abs(step) <= 0.0) return@flatMapIndexed emptyList()
        (0 until count).mapNotNull { index ->
            val p = a + index * step; val q = p + step
            val lower = min(p, q) - from; val upper = max(p, q) - from
            if (lower >= window || upper <= 0) null else VideoFilmstripTile(lower / window, upper / window, batch, index)
        }
    }
}

/** What a filmstrip shows after a pass: the batches read in this pass ([read], in [wanted] order; an empty answer is a real
 *  one and draws the flat colour), over the previous batches of the same media that still reach the wanted range and that
 *  no batch read in this pass covers. A batch not in [read] (a failed read, or one not started while playback holds the
 *  reads) keeps the previous tiles there. Merging the same reads again changes nothing, so a cancelled pass followed by
 *  another never doubles tiles. */
fun <T> VideoTimelineMath.filmstripMerge(previous: List<VideoFilmstripBatch<T>>, wanted: List<VideoFilmstripSpan>,
                                         read: Map<VideoFilmstripSpan, List<T>>): List<VideoFilmstripBatch<T>> {
    val item = wanted.firstOrNull()?.item ?: return emptyList()
    val fresh = wanted.mapNotNull { span -> read[span]?.let { VideoFilmstripBatch(span, it) } }
    val kept = previous.filter { old ->
        old.span.item == item && wanted.any { old.span.overlaps(it) } && fresh.none { old.span.overlaps(it.span) }
    }
    return kept + fresh
}

/** A clip's mapping between sequence time and its media's source time (speed, direction), from its snapshot JSON. */
data class VideoFilmstripClock(val start: Long, val sourceIn: Long, val sourceOut: Long, val speed: Double, val reverse: Boolean) {
    constructor(clip: JSONObject) : this(clip.optLong("start"), clip.optLong("sourceIn"), clip.optLong("sourceOut"),
        max(abs(if (clip.isNull("speed") || !clip.has("speed")) 1.0 else clip.optDouble("speed", 1.0)), 1e-9), clip.optBoolean("reverse"))
    /** The source tick shown at sequence tick [t]. Exact for the same offset into the clip, so a moved clip maps its tiles to
     *  the same source ticks. */
    fun source(t: Long): Long {
        val offset = floor((t - start) * speed).toLong()
        return if (reverse) sourceOut - offset else sourceIn + offset
    }
    /** The sequence tick (fractional) where source tick [s] shows. */
    fun sequence(s: Long): Double = start + (if (reverse) sourceOut - s else s - sourceIn).toDouble() / speed
}

/** One batch's place in its media: the source ticks at the start and end of its sequence range (in sequence order, so
 *  `from > to` on a reversed clip), its tile count and height. Tiles are kept and placed by this, never by sequence time. */
data class VideoFilmstripSpan(val item: Long, val from: Long, val to: Long, val count: Int, val height: Int) {
    constructor(request: VideoFilmstripRequest, clock: VideoFilmstripClock, item: Long) :
        this(item, clock.source(request.start), clock.source(request.start + request.duration), request.count, request.height)
    fun overlaps(other: VideoFilmstripSpan): Boolean =
        item == other.item && min(from, to) < max(other.from, other.to) && min(other.from, other.to) < max(from, to)
}

/** One batch's tiles, where they are in the media. */
data class VideoFilmstripBatch<T>(val span: VideoFilmstripSpan, val images: List<T>)

/**
 * Filmstrip tiles kept across culling and edits, keyed by where they are in the media ([VideoFilmstripSpan]): a moved or
 * rippled clip asks for the same spans and reads nothing again, and the project version never clears them (the adapter
 * keeps decoded tiles by media and time too, so a trim's new spans are cheap). Decoded bitmaps are bounded by bytes
 * ([budget], 48 MiB by default; [cost] of one image), least recently used first out, and dropped on memory pressure
 * ([trimMemory]). Each clip's last spans are remembered so a tile that scrolls back in shows them at once.
 *
 * Reads go to the engine one at a time, store-wide, run in [scope]: the engine's worker also runs Play and every edit, so
 * a batch of tile reads per visible clip would hold Play up. Further requests wait here (the latest per strip; a strip
 * that left the screen drops its own), and [gate] (not playing, not preparing) is asked again as each read is sent, so
 * once Play is pressed at most the one read already sent runs; [resume] sends the waiting ones when it opens again.
 * [removeAll] (a project opening or closing, a relink, memory pressure) moves [generation] on, which the strips read so
 * they read again. Main thread only. iOS twin: `VideoFilmstripStore`.
 */
class VideoFilmstripStore<T>(private val budget: Long = VideoFilmstrip.BUDGET, private val cost: (T) -> Long,
                             private val scope: CoroutineScope, private val gate: () -> Boolean = { true },
                             private val fetch: suspend (VideoFilmstripRequest) -> List<T>) {
    private class Entry<T>(val images: List<T>, val cost: Long)
    private class Pending<T>(val id: Long, val owner: Long, val request: VideoFilmstripRequest, val span: VideoFilmstripSpan,
                             val result: CompletableDeferred<List<T>?>)
    /** In access order: the eldest is the least recently used. */
    private val entries = LinkedHashMap<VideoFilmstripSpan, Entry<T>>(16, 0.75f, true)
    /** The one read sent to the engine; readers of its span share its result. */
    private var current: Pending<T>? = null
    /** Requests not sent yet, oldest first; at most one a strip. */
    private val queue = ArrayList<Pending<T>>()
    private var nextId = 0L
    private val clips = LinkedHashMap<Long, List<VideoFilmstripSpan>>(16, 0.75f, true)
    /** Moves on with every [removeAll]: part of each strip's read key, so the strips on screen read again. */
    var generation by mutableIntStateOf(0)
        private set
    /** Reads sent to the engine (a test probe). */
    var fetches = 0
        private set
    /** Requests waiting to be sent (a test probe). */
    val queued: Int get() = queue.size
    /** Bytes of decoded bitmaps kept. */
    var bytes = 0L
        private set

    /** A span already read (never starts a read); marks it recently used. */
    fun cached(span: VideoFilmstripSpan): List<T>? = entries[span]?.images

    /** Reads [request] (whose place in the media is [span]), once: readers of the same span share the read. Null when the
     *  read failed or was replaced by the strip's next request: nothing is kept, so the next pass reads again. An empty
     *  answer (no picture, unreadable media) is kept. A caller cancelled before its read was sent takes it off the queue. */
    suspend fun frames(request: VideoFilmstripRequest, span: VideoFilmstripSpan): List<T>? {
        cached(span)?.let { return it }
        current?.takeIf { it.span == span }?.let { return it.result.await() }
        // The strip's latest request wins.
        queue.indexOfFirst { it.owner == request.clip }.takeIf { it >= 0 }?.let { queue.removeAt(it).result.complete(null) }
        val pending = Pending(++nextId, request.clip, request, span, CompletableDeferred<List<T>?>())
        queue += pending
        pump()
        return try { pending.result.await() } catch (e: CancellationException) {
            // The strip left the screen: its request is never sent.
            if (queue.remove(pending)) pending.result.complete(null)
            throw e
        }
    }

    /** Sends the oldest waiting request when nothing is in flight and the gate is open now. */
    fun resume() = pump()

    private fun pump() {
        while (current == null && queue.isNotEmpty()) {
            if (!gate()) return
            val next = queue.removeAt(0)
            val hit = cached(next.span)
            if (hit != null) { next.result.complete(hit); continue }
            current = next
            fetches++
            val sent = generation
            scope.launch {
                var images: List<T>? = null
                try { images = fetch(next.request) } catch (e: CancellationException) { throw e } catch (e: Exception) { images = null }
                finally {
                    // Read for a project (or file) that is gone since: neither kept nor shown.
                    if (sent != generation) images = null
                    images?.let { insert(next.span, it) }
                    if (current === next) current = null
                    next.result.complete(images)
                    pump()
                }
            }
        }
    }

    private fun insert(span: VideoFilmstripSpan, images: List<T>) {
        val size = images.sumOf(cost)
        if (size > budget) return
        entries.remove(span)?.let { bytes -= it.cost }
        entries[span] = Entry(images, size)
        bytes += size
        val eldest = entries.entries.iterator()
        while (bytes > budget && eldest.hasNext()) { bytes -= eldest.next().value.cost; eldest.remove() }
    }

    fun remember(clip: Long, spans: List<VideoFilmstripSpan>) {
        clips[clip] = spans
        if (clips.size > MAX_CLIPS) clips.remove(clips.keys.first())
    }
    /** A clip's last tiles still kept (without marking them used). */
    fun last(clip: Long): List<VideoFilmstripBatch<T>> = clips[clip].orEmpty().mapNotNull { span ->
        entries.entries.firstOrNull { it.key == span }?.let { VideoFilmstripBatch(span, it.value.images) }
    }
    /** Forgets every tile and remembered clip and moves [generation] on. A read in flight finishes but is not kept. */
    fun removeAll() {
        entries.clear(); bytes = 0; clips.clear()
        generation += 1
        val waiting = queue.toList()
        queue.clear()
        for (pending in waiting) pending.result.complete(null)
    }
    /** `ComponentCallbacks2.onTrimMemory`: the app runs low, or its UI is hidden (the system may soon reclaim it). */
    fun trimMemory(level: Int) { if (clearsOn(level)) removeAll() }

    companion object {
        private const val MAX_CLIPS = 256
        /** Memory pressure levels that empty the store. */
        @Suppress("DEPRECATION")
        fun clearsOn(level: Int): Boolean = level >= ComponentCallbacks2.TRIM_MEMORY_RUNNING_LOW
        /** A decoded bitmap's bytes (4 a pixel). */
        fun cost(image: ImageBitmap): Long = image.width.toLong() * image.height * 4
    }
}

/**
 * A video clip's filmstrip over the culled window [from] until [to] (ticks): the flat video colour, then each tile as it
 * arrives, edge to edge with a 2 dp paper divider, each picture centred and cropped to fill its tile. Tiles are placed by
 * their source time through the clip's current mapping, so after a move, ripple or trim the previous tiles stay at the right
 * pictures until new ones arrive (an edit never blanks it). No read starts while [allowed] is false; the reads stop when
 * the tile leaves the culling window (its effect is cancelled); a failed read keeps the previous tiles and is tried again.
 */
@Composable internal fun VideoClipFilmstrip(store: VideoFilmstripStore<ImageBitmap>, clip: Long, item: Long, clock: VideoFilmstripClock,
                                            request: VideoFilmstripRequest?, from: Long, to: Long, allowed: Boolean, modifier: Modifier = Modifier) {
    // The store's generation: a clear (another project, a relink) reads again and drops what was shown.
    val generation = store.generation
    var loaded by remember { mutableStateOf(store.last(clip)) }
    var loadedGeneration by remember { mutableIntStateOf(generation) }
    val batches = remember(request) { request?.let { VideoTimelineMath.filmstripBatches(it) }.orEmpty() }
    val spans = remember(batches, clock, item) { batches.map { VideoFilmstripSpan(it, clock, item) } }
    LaunchedEffect(batches, spans, allowed, generation) {
        // Tiles from before a clear belong to another project or file.
        if (loadedGeneration != generation) { loaded = store.last(clip); loadedGeneration = generation }
        if (batches.isEmpty()) { loaded = emptyList(); return@LaunchedEffect }
        for (attempt in 0..RETRIES) {
            if (attempt > 0) delay(attempt * 1000L)
            val got = HashMap<VideoFilmstripSpan, List<ImageBitmap>>()
            var failed = false
            for ((batch, span) in batches.zip(spans)) {
                val hit = store.cached(span)
                if (hit != null) { got[span] = hit; continue }
                // Playing or preparing: no read starts; the previous tiles stay there.
                if (!allowed || !isActive) continue
                val images = store.frames(batch, span)
                if (images != null) got[span] = images else failed = true
                // Fill in as each batch lands, over the previous tiles.
                loaded = VideoTimelineMath.filmstripMerge(loaded, spans, got)
            }
            loaded = VideoTimelineMath.filmstripMerge(loaded, spans, got)
            store.remember(clip, loaded.map { it.span })
            if (!failed || !allowed) return@LaunchedEffect
        }
    }
    val fill = VideoClipColors.video
    val paper = MaterialTheme.colorScheme.surface
    // Until the next read pass runs, a clear shows the flat colour, never the earlier project's tiles.
    val shown = if (loadedGeneration == generation) loaded else emptyList()
    val tiles = VideoTimelineMath.filmstripTiles(shown.map { it.span to it.images.size }, clock, from, to)
    Canvas(modifier.fillMaxSize().semantics { hideFromAccessibility() }) {
        drawRect(fill)
        val edges = ArrayList<Float>(tiles.size)
        for (tile in tiles) {
            val image = shown[tile.batch].images[tile.index]
            val left = (tile.start * size.width).toFloat(); val right = (tile.end * size.width).toFloat()
            val width = right - left
            if (image.width <= 0 || image.height <= 0 || width <= 0f) continue
            // Fill the tile, centred: the part of the picture with the tile's aspect.
            val tileAspect = width / size.height
            val imageAspect = image.width.toFloat() / image.height
            val src = if (imageAspect > tileAspect) {
                val w = (image.height * tileAspect).roundToInt().coerceIn(1, image.width)
                IntOffset((image.width - w) / 2, 0) to IntSize(w, image.height)
            } else {
                val h = (image.width / tileAspect).roundToInt().coerceIn(1, image.height)
                IntOffset(0, (image.height - h) / 2) to IntSize(image.width, h)
            }
            // Only the part of the tile inside the window (a tile cut by the window's edge keeps its picture's scale).
            val l = max(0f, left); val r = min(size.width, right)
            if (r <= l) continue
            val srcLeft = src.first.x + ((l - left) / width * src.second.width).roundToInt()
            val srcWidth = ((r - l) / width * src.second.width).roundToInt().coerceAtLeast(1)
            drawImage(image, IntOffset(srcLeft.coerceIn(0, image.width - 1), src.first.y), IntSize(srcWidth.coerceAtMost(image.width - srcLeft.coerceIn(0, image.width - 1)), src.second.height),
                IntOffset(l.roundToInt(), 0), IntSize((r - l).roundToInt().coerceAtLeast(1), size.height.roundToInt()))
            edges += right
        }
        val divider = 2 * density
        for (x in edges) if (x > 1 && x < size.width - 1) drawRect(paper, Offset(x - divider / 2, 0f), Size(divider, size.height))
    }
}

/** Passes after a failed read: each waits a little longer. */
private const val RETRIES = 3

/** Reads playback's phase for one filmstrip, so starting or stopping playback (and a preparing progress tick) never
 *  recomposes the timeline's rows (B8): only this leaf reads it, and the strip below only sees the gate flip. */
@Composable internal fun VideoGatedFilmstrip(model: VideosModel, clip: JSONObject, request: VideoFilmstripRequest?, from: Long, to: Long, modifier: Modifier = Modifier) {
    val phase = model.playback.phase.collectAsState()
    val allowed by remember(phase) { derivedStateOf { VideoFilmstripGate.allowed(phase.value) } }
    val clock = VideoFilmstripClock(clip)
    VideoClipFilmstrip(model.filmstrips, clip.optLong("clip"), clip.optLong("item"), clock, request, from, to, allowed, modifier)
}
