package com.usesenko.app.videos

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.awaitLongPressOrCancellation
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.drag
import androidx.compose.foundation.gestures.FlingBehavior
import androidx.compose.foundation.gestures.ScrollScope
import androidx.compose.foundation.gestures.ScrollableDefaults
import androidx.compose.foundation.interaction.collectIsDraggedAsState
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.PointerInputChange
import androidx.compose.ui.input.pointer.positionChanged
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.onPlaced
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalViewConfiguration
import androidx.compose.ui.platform.ViewConfiguration
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.hideFromAccessibility
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.setProgress
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.zIndex
import com.usesenko.app.BuildConfig
import com.usesenko.app.R
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONObject
import kotlin.math.abs
import java.util.Locale
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.roundToLong
import com.usesenko.app.ui.direction.KeepLtr
import com.usesenko.app.ui.theme.rememberSenkoHaptics
import com.usesenko.app.ui.theme.SenkoIconSize

/** A clip edge: `in` (its start) or `out` (its end), as `timeline.trim` and the transition commands name them. */
enum class VideoEdge(val id: String) { IN("in"), OUT("out") }

/** The timeline's pure geometry: scrolling, zoom, trim limits and snapping. Frames for positions, ticks for edits.
 *  iOS twin: `VideoTimelineMath` (VideoTimeline.swift); the same functions and ranges. */
object VideoTimelineMath {
    /** The zoom factor's range, relative to the whole sequence fitting the width. */
    val ZOOM_RANGE = 0.25..16.0
    /** Snapping reaches this far (dp on screen) to the playhead and other clip edges. */
    const val SNAP_DP = 8f
    /** Room before frame 0: the playhead head's and the first In grip's 48 dp hit regions stay whole at frame 0. */
    const val LEAD = 24f
    /** A trim grip's 48 dp hit region is centred on its clip's edge: it reaches this far past it (over the tile's lane). */
    const val GRIP_REACH = 24f
    /** The "+" between two clips takes taps this wide (its 24 dp capsule and 4 dp either side): the rest of the clip it
     *  sits on still selects that clip. */
    const val ADD_TRANSITION_TARGET = 32f
    /** The "+" tile's hit region starts this far past the first video track's last clip: past the reach of that clip's
     *  Out grip (drawn above it while the clip is selected), with 2 dp between them, so the tile keeps its whole 48 dp
     *  target and its 30 dp dashed tile (centred, 38 dp past the edge) stays in full view. */
    const val ADD_END_OFFSET = GRIP_REACH + 2f
    const val ADD_END_HIT = 48f
    /** Room after the end: the "+" tile's 48 dp hit region ([ADD_END_OFFSET] to [ADD_END_OFFSET] + [ADD_END_HIT] past the
     *  first video track's last clip, which holds the last Out grip's [GRIP_REACH]) and 2 dp more, when that clip ends
     *  the sequence. */
    const val TAIL = ADD_END_OFFSET + ADD_END_HIT + 2f
    /** The "+" tile's hit region (dp past the last clip's edge) and a selected last clip's Out grip's: side by side, never
     *  overlapping (the grip is drawn above the tile and would take the overlap). */
    fun addEndHit(): ClosedFloatingPointRange<Float> = ADD_END_OFFSET..(ADD_END_OFFSET + ADD_END_HIT)
    fun outGripHit(): ClosedFloatingPointRange<Float> = -GRIP_REACH..GRIP_REACH

    /** The clip on [track] under [ticks] when that lies outside [clip] past its [edge] (before its start for In, from its
     *  end on for Out): what a tap on the outer half of that edge's grip is on. */
    fun clipBeside(clip: JSONObject, edge: VideoEdge, ticks: Long, track: JSONObject): JSONObject? {
        if (if (edge == VideoEdge.IN) ticks >= clip.optLong("start") else ticks < clip.optLong("end")) return null
        return track.optJSONArray("items").objects().firstOrNull { it.optLong("clip") != clip.optLong("clip") && it.optLong("start") <= ticks && ticks < it.optLong("end") }
    }

    /** Dp a frame: at zoom 1 the whole sequence ([duration] frames) fits the [viewport] between [lead] and [tail] of room. */
    fun scale(viewport: Float, lead: Float, tail: Float, duration: Long, zoom: Double): Double =
        max(1f, viewport - lead - tail).toDouble() / max(1L, duration) * zoom

    /** The frames the timeline lays out (its scale, content width, lane backgrounds and ruler): the sequence's, or ten
     *  seconds while it is empty, so an empty timeline's ruler reads 0:00 … 0:10 as the mockup shows. Scrubbing, timecodes
     *  and edits keep the real duration. iOS twin: `VideoTimelineMath.layoutSpan`. */
    fun layoutSpan(durationFrames: Long, fps: Long): Long = if (durationFrames > 0) durationFrames else 10 * max(1L, fps)

    /** Ruler steps land on whole seconds (or whole frames when zoomed in) and stay at least 72 dp apart, and at least a
     *  label's [width] + 12 (a frame-suffixed "0:01.06" or an hour's "1:00:00"), so labels never crowd. */
    fun rulerStep(span: Long, fps: Long, scale: Double, width: (String) -> Float): Long =
        (listOf(1L, 2L, 5L, 10L) + listOf(1L, 2L, 5L, 10L, 15L, 30L, 60L, 120L, 300L, 600L, 1800L, 3600L).map { it * fps }).firstOrNull { candidate ->
            candidate * scale >= max(72f, width(rulerLabel(span, candidate, fps)) + 12f)
        } ?: (3600L * fps)

    /** The labelled ticks in the culling [window] of a [span]-frame layout. */
    fun rulerMarks(window: LongRange, span: Long, step: Long): List<Long> {
        val last = minOf(window.last, span)
        val first = (window.first + step - 1) / step * step
        return if (first <= last) (first..last step step).toList() else emptyList()
    }

    /** The scrolled content's width: [duration] frames at [scale] dp a frame. */
    fun contentWidth(duration: Long, scale: Double): Float = (max(0L, duration) * scale).toFloat()

    /** The frames a viewport [width] wide shows when scrolled [offset] dp in (a partial frame at either end counts). */
    fun visibleRange(offset: Float, width: Float, scale: Double): LongRange {
        val s = max(scale, 1e-9)
        val lower = max(0L, floor(offset / s).toLong())
        return lower..max(lower, ceil((offset + width) / s).toLong())
    }

    /** A clip `start until end` (frames) is drawn when it reaches into [range]; the rest are culled. */
    fun overlaps(start: Long, end: Long, range: LongRange): Boolean = start <= range.last && end > range.first

    data class Zoom(val scale: Double, val offset: Float)

    /** Zooms [scale] (the zoom factor) by [factor], clamped to [ZOOM_RANGE], keeping the playhead at the same screen x:
     *  [playheadX] is its x in the viewport (dp past frame 0's), [offset] the scroll offset. Returns the new factor and
     *  offset (never before the start). */
    fun zoom(scale: Double, factor: Double, playheadX: Float, offset: Float): Zoom {
        val next = (scale * factor).coerceIn(ZOOM_RANGE)
        val k = (next / max(scale, 1e-9)).toFloat()
        return Zoom(next, max(0f, (playheadX + offset) * k - playheadX))
    }

    /**
     * How far (ticks) a drag of [dragTicks] may move [clip]'s [edge]: the clip keeps at least one frame and never reaches
     * before its media's start or past its end (`mediaStart` / `mediaDuration` from the snapshot; a null duration is
     * unlimited, as stills, mattes and titles). Speed converts media to timeline time; a reversed clip uses the other end.
     */
    fun trimDelta(edge: VideoEdge, dragTicks: Long, clip: JSONObject, frameTicks: Long): Long {
        val duration = clip.optLong("duration")
        val speed = max(abs(if (clip.isNull("speed")) 1.0 else clip.optDouble("speed", 1.0)), 1e-9)
        val reverse = clip.optBoolean("reverse")
        val head = max(0L, clip.optLong("sourceIn") - clip.optLong("mediaStart"))
        val tail: Long? = if (clip.isNull("mediaDuration")) null else max(0L, clip.optLong("mediaDuration") - clip.optLong("sourceOut"))
        fun timeline(media: Long) = floor(media / speed).toLong()
        return when (edge) {
            VideoEdge.IN -> {
                val handle = if (reverse) tail else head
                val lower = handle?.let { -timeline(it) } ?: Long.MIN_VALUE
                min(duration - frameTicks, max(lower, dragTicks))
            }
            VideoEdge.OUT -> {
                val handle = if (reverse) head else tail
                val lower = -(duration - frameTicks)
                val upper = max(lower, handle?.let(::timeline) ?: Long.MAX_VALUE)
                min(upper, max(lower, dragTicks))
            }
        }
    }

    /** A regular trim also stops at the neighbouring clips ([previousEnd], [nextStart], ticks); a ripple trim pushes them. */
    fun trimRoom(edge: VideoEdge, clip: JSONObject, previousEnd: Long, nextStart: Long?, ripple: Boolean): LongRange {
        if (ripple) return Long.MIN_VALUE..Long.MAX_VALUE
        return when (edge) {
            VideoEdge.IN -> min(0L, previousEnd - clip.optLong("start"))..Long.MAX_VALUE
            VideoEdge.OUT -> Long.MIN_VALUE..(nextStart?.let { max(0L, it - clip.optLong("end")) } ?: Long.MAX_VALUE)
        }
    }

    /** [ticks], or the nearest candidate within [within] of it. */
    fun snap(ticks: Long, candidates: List<Long>, within: Long): Long =
        candidates.filter { abs(it - ticks) <= within }.minByOrNull { abs(it - ticks) } ?: ticks

    /** The frame at the viewport's leading edge when scrolled [offset] dp in at [scale] dp a frame, past [lead] dp of room
     *  before frame 0: 0 while that room shows (or on an overscroll). */
    fun leadingFrame(offset: Float, scale: Double, lead: Float): Long =
        if (offset <= lead) 0L else ((offset - lead) / max(scale, 1e-9)).roundToLong()

    /** The scroll offset that puts frame [leading] at the viewport's leading edge (frame 0: no scroll), clamped to the last
     *  viewport of a [contentWidth]-wide content (0 when it is narrower than the [viewport]). A width change keeps the
     *  frame: the same frame at the new scale. */
    fun offset(leading: Long, scale: Double, lead: Float, contentWidth: Float, viewport: Float): Float =
        if (leading <= 0) 0f else max(0f, min(contentWidth - viewport, lead + (leading * scale).toFloat()))

    /** [points] dp on screen as ticks at [scale] dp a frame. */
    fun snapTicks(points: Float, scale: Double, frameTicks: Long): Long = (points / max(scale, 1e-9) * frameTicks).roundToLong()

    /** Where each clip of one row ([items]) shows: the snapshot's place, or the live trim / move ([edit], on this row); with
     *  [ripple], the clips after a trimmed one follow its end (the edited clip's end is looked up once per row). */
    internal fun shownSpans(items: List<JSONObject>, edit: TimelineEdit?, ripple: Boolean): List<Pair<Long, Long>> {
        val editedEnd = edit?.let { e ->
            if (e.kind != TimelineEdit.Kind.MOVE && ripple) {
                if (BuildConfig.DEBUG) VideoTimelineProbe.rippleLookups++
                items.firstOrNull { it.optLong("clip") == e.clip }?.optLong("end")
            } else null
        }
        return items.map { clip ->
            val start = clip.optLong("start"); val end = clip.optLong("end")
            val e = edit ?: return@map start to end
            val d = e.delta
            if (e.clip == clip.optLong("clip")) return@map when (e.kind) {
                TimelineEdit.Kind.MOVE -> (start + d) to (end + d)
                TimelineEdit.Kind.TRIM_IN -> if (ripple) start to (end - d) else (start + d) to end
                TimelineEdit.Kind.TRIM_OUT -> start to (end + d)
            }
            if (editedEnd != null && start >= editedEnd) { val shift = if (e.kind == TimelineEdit.Kind.TRIM_OUT) d else -d; return@map (start + shift) to (end + shift) }
            start to end
        }
    }

    /** Source ticks one waveform read may span: 5 minutes (the engine refuses more than 10 of source, whatever the speed). */
    const val WAVEFORM_SEGMENT_SOURCE_TICKS = 300L * 254_016_000_000L
    /** A segment's width at its zoom bucket (dp): 1536, read as up to 512 peaks (3 dp each). */
    const val WAVEFORM_SEGMENT_DP = 1536.0

    /** The reads that cover [from] until [to] (ticks) of a clip. The clip is cut into fixed segments from its start: at most
     *  5 minutes of source, and at most 1536 dp at the zoom bucket (the clip's [fullWidth] down to a power of two), so a long
     *  clip gets a waveform and a zoomed-in one keeps about one peak per 3 dp. A segment is read once per (clip, version,
     *  bucket, segment) and the culling window only slices it ([waveformBars]): a scroll reads nothing new until a segment
     *  comes into view. iOS twin: `VideoTimelineMath.waveformRequests`. */
    fun waveformRequests(clip: JSONObject, fullWidth: Float, version: String, from: Long, to: Long): List<VideoWaveformRequest> {
        val start = clip.optLong("start"); val duration = max(0L, clip.optLong("end") - start)
        val lower = max(from, start); val upper = min(to, start + duration)
        if (duration <= 0 || fullWidth < 1f || upper <= lower) return emptyList()
        val bucket = Integer.highestOneBit(fullWidth.toInt()).toDouble()
        val speed = max(1.0, abs(if (clip.isNull("speed")) 1.0 else clip.optDouble("speed", 1.0)))
        val bySource = WAVEFORM_SEGMENT_SOURCE_TICKS / speed
        val byPoints = duration * WAVEFORM_SEGMENT_DP / bucket
        val segment = max(1L, minOf(bySource, byPoints, duration.toDouble()).toLong())
        val first = (lower - start) / segment; val last = (upper - 1 - start) / segment
        return (first..last).map { k ->
            val segmentStart = start + k * segment; val length = min(segment, start + duration - segmentStart)
            val points = length * bucket / duration
            VideoWaveformRequest(clip.optLong("clip"), segmentStart, length, (points / 3).toInt().coerceIn(16, 512), version)
        }
    }

    /** The bars that draw [from] until [to] (ticks) from the segments read so far, in order: each peak at its own time, as
     *  a fraction of the window. Segments hold different peak counts (at least 16 each, whatever their length), so a short
     *  tail segment's peaks take its own share of the window, never a share by count. iOS twin: `waveformBars`. */
    fun waveformBars(loaded: List<Pair<VideoWaveformRequest, List<Float>>>, from: Long, to: Long): List<VideoWaveformBar> {
        if (to <= from) return emptyList()
        val span = (to - from).toDouble()
        return loaded.sortedBy { it.first.start }.flatMap { (request, peaks) ->
            val end = request.start + request.duration
            if (peaks.isEmpty() || request.duration <= 0 || to <= request.start || from >= end) return@flatMap emptyList()
            val step = request.duration.toDouble() / peaks.size
            val lower = floor((max(from, request.start) - request.start) / step).toInt().coerceAtLeast(0)
            val upper = ceil((min(to, end) - request.start) / step).toInt().coerceAtMost(peaks.size)
            val offset = (request.start - from).toDouble()
            (lower until upper).map { index ->
                val a = offset + index * step
                VideoWaveformBar((a / span).coerceAtLeast(0.0), ((a + step) / span).coerceAtMost(1.0), peaks[index])
            }
        }
    }

    /** `m:ss`, with `.ff` frames only when the step is under a second; hours for an hour or more. Western digits in every
     *  language, as [timecode]. */
    fun rulerLabel(frame: Long, step: Long, fps: Long): String {
        val seconds = frame / fps
        val base = if (seconds >= 3600) "%d:%02d:%02d".format(Locale.ROOT, seconds / 3600, seconds / 60 % 60, seconds % 60) else "${seconds / 60}:${"%02d".format(Locale.ROOT, seconds % 60)}"
        return if (step < fps) "$base.${"%02d".format(Locale.ROOT, frame % fps)}" else base
    }
}

/**
 * Which scroll-state changes write the model's leading frame (one per scroll-state emission, in order): the user's own
 * scrolling only, a drag or its fling, and once more for the position it ends at (a fling settling, or a slow drag that
 * ends with no fling). Never a programmatic scroll (a restore after a width change, a zoom, paging along: those note
 * themselves or must not), nor the scroll state clamping its value when the content narrows. iOS twin: the timeline's
 * `scroll.userDriven` (onScrollPhaseChange).
 */
class VideoScrollWriteBack {
    /** The last emission was the user's: the next one, once they stop, is where they ended. */
    private var user = false
    fun notes(dragged: Boolean, flinging: Boolean, programmatic: Boolean): Boolean {
        val now = !programmatic && (dragged || flinging)
        val settled = !now && user && !programmatic
        user = now
        return now || settled
    }
}

/** Ruler label widths, measured once per label shape (digits as 0: one per step kind and length) and locale, never per
 *  redraw (V2 parked item). iOS twin: `VideoRulerLabelWidths`. */
class VideoRulerLabelWidths(private val measure: (String) -> Float) {
    private val cache = HashMap<String, Float>()
    fun width(text: String, locale: String): Float {
        val shape = text.map { if (it.isDigit()) '0' else it }.joinToString("")
        return cache.getOrPut("$locale|$shape") { measure(shape) }
    }
}

/** Test probes for the timeline's per-frame work (B8): how often a track row and the toolbar compose, and how often the
 *  ripple preview looks up an edited clip's end. Debug builds only (as iOS's `#if DEBUG`). */
internal object VideoTimelineProbe {
    var rowBuilds = 0
    var rippleLookups = 0
    /** How often the timeline's toolbar composes (VideoTimelineToolbar), and its clip actions and zoom group (each its own
     *  composable): never on a frame tick. */
    var toolbarBuilds = 0
    var clipActionBuilds = 0
    var zoomGroupBuilds = 0
}

/** One read of a clip's peaks (host op `clipWaveform`): [duration] ticks from [start] in [bins] peaks, at a project
 *  [version]. */
data class VideoWaveformRequest(val clip: Long, val start: Long, val duration: Long, val bins: Int, val version: String)

/** One peak placed in a waveform's window: [start] until [end] as fractions of its width. */
data class VideoWaveformBar(val start: Double, val end: Double, val peak: Float)

/** Clip peaks kept across culling: a tile that scrolls out and back, or a window that moves, reads nothing again. Only
 *  the latest version's peaks are kept. Main thread only. iOS twin: `VideoWaveformCache`. */
class VideoWaveformCache(private val fetch: suspend (VideoWaveformRequest) -> List<Float>) {
    /** Reads sent to the engine (a test probe). */
    var fetches = 0
        private set
    private val entries = HashMap<VideoWaveformRequest, CompletableDeferred<List<Float>?>>()
    private var version: String? = null
    suspend fun peaks(request: VideoWaveformRequest): List<Float> {
        if (request.version != version) { entries.clear(); version = request.version }
        entries[request]?.let { return it.await().orEmpty() }
        fetches++
        val entry = CompletableDeferred<List<Float>?>()
        entries[request] = entry
        val peaks = try { fetch(request) } catch (e: CancellationException) { entries.remove(request); entry.complete(null); throw e } catch (e: Exception) { null }
        // A failed read (the engine busy, the clip gone) is not kept: the next ask reads again.
        if (peaks == null && entries[request] === entry) entries.remove(request)
        entry.complete(peaks)
        return peaks.orEmpty()
    }
}

/** A trim or move in progress (or sent and held until the engine answers): drawn locally, written once on release. */
internal data class TimelineEdit(val clip: Long, val track: Long, val kind: Kind, val delta: Long, val revision: String?, val held: Boolean = false) {
    enum class Kind { TRIM_IN, TRIM_OUT, MOVE }
    val edge: VideoEdge? get() = when (kind) { Kind.TRIM_IN -> VideoEdge.IN; Kind.TRIM_OUT -> VideoEdge.OUT; Kind.MOVE -> null }
}

/** After a hold, the finger moves this far (dp) before it is a move; lifted sooner, the hold opens the clip's menu. */
internal object VideoHoldSlop { const val DP = 8f }

/** A long press of 0.35 s for a clip's hold-and-drag (iOS's), whatever the system's default. */
private class HoldConfiguration(base: ViewConfiguration) : ViewConfiguration by base {
    override val longPressTimeoutMillis: Long get() = 350
}

/** A library row's length, `m:ss`, in Western digits as the editor's timecodes. */
internal fun videoLibraryDuration(seconds: Double): String = "${(seconds / 60).toLong()}:${"%02d".format(Locale.ROOT, (seconds % 60).toLong())}"

/** The playhead's and the sequence's timecode (the viewer bar, the ruler's marks, TalkBack's clip ranges): hours appear
 *  only for sequences an hour or longer, so the readout fits narrow phones. Western digits in every language (Locale.ROOT):
 *  a locale's own digits (Arabic's ٠١٢…) would draw as dots in the monospaced run. iOS's String(format:) is the same. */
internal fun timecode(frame: Long, fps: Long, duration: Long): String {
    val seconds = frame / fps
    if (duration < 3600 * fps) return "%02d:%02d:%02d".format(Locale.ROOT, seconds / 60, seconds % 60, frame % fps)
    return "%02d:%02d:%02d:%02d".format(Locale.ROOT, seconds / 3600, seconds / 60 % 60, seconds % 60, frame % fps)
}

/**
 * The sequence timeline (V3): it scrolls the whole sequence (clips outside the view are culled), zooms around the playhead
 * (buttons and pinch, 0.25…16× of the fitted width), scrubs from the ruler and the playhead's ember head, trims the selected
 * clip from its ember grips (ripple when the capsule's toggle is on), moves a clip held for 0.35 s, and shows each video
 * track's transitions as chips ("+" at the selected clip's cuts). Each gesture draws locally and sends one command on
 * release. [editsLocked]: a form is open; the ruler and the playhead head still scrub, clip selection, trim, move and the
 * chips wait until it closes. While Ask Senko holds the editor the same split holds: the ruler, the playhead head and the
 * zoom work (the model parks the playhead until Ask lets go), the clips and "Add media" wait. iOS twin: `VideoTimeline`
 * (VideoTimeline.swift).
 *
 * Its top row is the toolbar ([VideoTimelineToolbar]: "+ Media", the clip actions with [clipActions], the zoom group, the
 * slider in [wide]). Each empty track offers an "Add media"
 * slot at frame 0; populated tracks offer a "+" after their last clip that moves the playhead to the track's end and
 * opens Media ([addMedia]). [chooseClipAction]: a toolbar clip action, for the selected clip. [scrollsTracks]: the timeline
 * panel, where only the tracks scroll up and down under the toolbar, which stays put (it fills the height given); off where
 * the whole column scrolls (the large-text column, tabletop's scrolling flat half): the toolbar scrolls with it there.
 */
@Composable internal fun Timeline(model: VideosModel, wide: Boolean = false, clipActions: Boolean = false, editsLocked: Boolean = false,
                                  scrollsTracks: Boolean = false, addMedia: () -> Unit = {}, chooseClipAction: (VideoContextAction) -> Unit = {}) {
    val timeline = model.timeline
    val resources = LocalContext.current.resources
    val density = LocalDensity.current.density
    val haptics = rememberSenkoHaptics()
    /** The zoom factor and the leading frame live on the model (`timelineZoom`, `timelineLeadingFrame`), so a layout change
     *  that moves or rebuilds this view keeps them. */
    val zoom = model.timelineZoom
    var scrubFrame by remember { mutableStateOf<Long?>(null) }
    /** The model took at least one scrub of the current drag. */
    var scrubStarted by remember { mutableStateOf(false) }
    var edit by remember { mutableStateOf<TimelineEdit?>(null) }
    var snapTarget by remember { mutableStateOf<Long?>(null) }
    var pinching by remember { mutableStateOf(false) }
    val durationFrames = model.sequence.optLong("durationFrames")
    val duration = durationFrames.coerceAtLeast(1)
    val rate = model.sequence.optJSONObject("settings")?.optJSONObject("frame_rate")
    val fps = Math.round((rate?.optDouble("num", 30.0) ?: 30.0) / (rate?.optDouble("den", 1.0) ?: 1.0).coerceAtLeast(1.0)).coerceAtLeast(1)
    /** The frames laid out: [duration], or ten seconds while the sequence is empty ([VideoTimelineMath.layoutSpan]). */
    val span = VideoTimelineMath.layoutSpan(durationFrames, fps)
    val tpf = model.ticksPerFrame.coerceAtLeast(1)
    val idle = !model.busy && model.recordingSince == null
    /** Clip selection, trim, move, the transition chips and "Add media" wait: a form is open, or Ask Senko holds the editor. */
    val clipsLocked = VideoTimelineToolbarRules.clipsLocked(editsLocked, model.askHolding)
    /** The empty slot and the "+" tile (as "+ Media"). */
    val addEnabled = VideoTimelineToolbarRules.addEnabled(idle, clipsLocked)
    /** The ruler, the playhead head and the zoom: they wait for other work or a recording, never for Ask Senko. */
    val viewIdle = (!model.busy || model.askHolding) && model.recordingSince == null
    var viewportWidth by remember { mutableFloatStateOf(300f) }
    // Track headers, rows and the ruler grow with the font scale so labels stay whole.
    val fontScale = LocalDensity.current.fontScale.coerceIn(1f, 2f)
    val headerWidth = 56f * fontScale.coerceAtMost(1.6f)
    val rulerHeight = 16 + 12 * fontScale
    val rowHeight = maxOf(52f, 32 + 20 * fontScale)
    /** Room before frame 0 and after the end (the last Out grip's and the "+" tile's regions): [VideoTimelineMath.LEAD],
     *  [VideoTimelineMath.TAIL]. */
    val lead = VideoTimelineMath.LEAD
    val tail = VideoTimelineMath.TAIL
    /** Above the ruler, so the playhead head's 48 dp hit region fits inside the scrolled content. */
    val top = 6f
    /** The scrolling part's width (the headers stay fixed). */
    val trackViewport = max(1f, viewportWidth - headerWidth)
    fun scaleFor(viewport: Float, zoomFactor: Double = zoom) = VideoTimelineMath.scale(viewport, lead, tail, span, zoomFactor)
    /** Dp a frame: the whole sequence fits at zoom 1. */
    val scale = scaleFor(trackViewport)
    val contentWidth = lead + VideoTimelineMath.contentWidth(span, scale) + tail
    fun x(frame: Long) = lead + (frame * scale).toFloat()
    fun xt(ticks: Long) = lead + (ticks.toDouble() / tpf * scale).toFloat()
    val scroll = rememberScrollState()
    val chunkWidth = max(1f, trackViewport / 2)
    /** Which half-viewport the scroll offset is in: the culling window moves (and the rows recompose) only when it changes. */
    val chunk by remember(chunkWidth, density) { derivedStateOf { (scroll.value / density / chunkWidth).toInt() } }
    /** The frames drawn: the viewport and a viewport either side, in half-viewport steps. */
    val window = VideoTimelineMath.visibleRange((chunk - 2) * chunkWidth - lead, trackViewport * 3, scale)
    /** The playhead now: called from handlers and leaf composables only, so the timeline itself (and its rows) never
     *  reads `model.frame` while composing (B8). */
    fun playhead() = scrubFrame ?: model.frame
    val revision = model.snapshot.opt("revision")?.toString()
    val videoTrackIds = model.sequence.optJSONArray("video").objects().map { it.optLong("id") }.toSet()

    /** The scroll offset that shows frame [frame] at the viewport's leading edge at the current scale (VideoTimelineMath). */
    fun offsetFor(frame: Long) = VideoTimelineMath.offset(frame, scale, lead, contentWidth, trackViewport)
    /** The model's leading frame for scroll [offset] at the current scale. */
    fun noteLeadingFrame(offset: Float) {
        val frame = VideoTimelineMath.leadingFrame(offset, scale, lead)
        if (frame != model.timelineLeadingFrame) model.timelineLeadingFrame = frame
    }
    // Programmatic scrolls wait (briefly) for the content to be wide enough, so a zoom never clamps to the old width.
    var scrollRequest by remember { mutableStateOf<Pair<Float, Int>?>(null) }
    /** Scrolls to [offset] dp. [note]: the model's leading frame follows (a zoom, the playhead paging along); a restore
     *  after a width change doesn't write it, so a clamp at one width never loses the frame for the next. */
    fun scrollTo(offset: Float, note: Boolean = true) {
        if (note) noteLeadingFrame(offset)
        scrollRequest = offset to ((scrollRequest?.second ?: 0) + 1)
    }
    /** A programmatic scroll is running (a restore, a zoom, paging along): its offsets are never the user's. */
    val programmatic = remember { booleanArrayOf(false) }
    LaunchedEffect(scrollRequest) {
        val (offset, _) = scrollRequest ?: return@LaunchedEffect
        val px = (max(0f, offset) * density).roundToInt()
        withTimeoutOrNull(500) { snapshotFlow { scroll.maxValue }.first { it >= px } }
        programmatic[0] = true
        try { scroll.scrollTo(px) } finally { programmatic[0] = false }
    }
    // A rotation, the Fold unfolding, a font scale or a layout-mode change rescales the frames: scroll back to the model's
    // leading frame at the new scale (the zoom factor is relative to the width, so it stays). Not written back.
    val viewportSeen = remember { floatArrayOf(trackViewport) }
    SideEffect {
        if (viewportSeen[0] != trackViewport) {
            viewportSeen[0] = trackViewport
            scrollTo(offsetFor(model.timelineLeadingFrame), note = false)
        }
    }
    // A new arrangement (or a project reopened in it) starts where the model's timeline was. The viewport may not be
    // measured yet, so this doesn't write the frame back (the width's restore above runs again once it is).
    LaunchedEffect(Unit) { scrollTo(offsetFor(model.timelineLeadingFrame), note = false) }
    // Only the user's scrolls move the model's leading frame (VideoScrollWriteBack): a drag, its fling, and the position
    // they end at, once. A width change re-lays the content (the scroll state may clamp its value) before the restore
    // runs: those offsets are not the user's and must not overwrite the frame being restored.
    val dragged = scroll.interactionSource.collectIsDraggedAsState()
    val flinging = remember { mutableStateOf(false) }
    val noteUserScroll by rememberUpdatedState { px: Int -> noteLeadingFrame(px / density) }
    LaunchedEffect(scroll) {
        val writeBack = VideoScrollWriteBack()
        // The drag and fling flags are part of the key, so a drag that ends with no fling (a slow drag: zero velocity)
        // still emits once with both off, and that settled position is written.
        snapshotFlow { Triple(scroll.value, dragged.value, flinging.value) }.collect { (px, isDragged, isFlinging) ->
            if (writeBack.notes(dragged = isDragged, flinging = isFlinging, programmatic = programmatic[0])) noteUserScroll(px)
        }
    }
    val defaultFling = ScrollableDefaults.flingBehavior()
    val fling = remember(defaultFling) {
        object : FlingBehavior {
            override suspend fun ScrollScope.performFling(initialVelocity: Float): Float {
                flinging.value = true
                try { return with(defaultFling) { performFling(initialVelocity) } } finally { flinging.value = false }
            }
        }
    }
    // The zoom keys (VideoKeys) changed the model's zoom and leading frame: show that frame at the new scale.
    LaunchedEffect(model.editorView.timelineScrollRequest) { scrollTo(offsetFor(model.timelineLeadingFrame), note = false) }
    // While the playhead moves (playback or a step), the view pages along so it stays in sight. A leaf reads the frame.
    PlayheadFollow(model) { frame ->
        if (scrubFrame != null || edit != null || pinching) return@PlayheadFollow
        val screen = x(frame) - scroll.value / density
        if (screen < 0 || screen > trackViewport - 16) scrollTo((x(frame) - trackViewport / 4).coerceIn(0f, max(0f, contentWidth - trackViewport)))
    }
    // The engine answered (the held edit is now the snapshot's), or something else changed the sequence under a live
    // gesture: drop it without writing. Playback starting drops a live one too.
    LaunchedEffect(revision) { edit?.let { if (it.held || it.revision != revision) { edit = null; snapTarget = null } } }
    LaunchedEffect(model.isPlaying) { if (model.isPlaying && edit?.held == false) { edit = null; snapTarget = null } }
    // A sent edit that never produced a revision (refused): stop drawing it.
    LaunchedEffect(edit?.held, edit?.revision) { if (edit?.held == true) { delay(3000); if (edit?.held == true) edit = null } }
    LaunchedEffect(snapTarget) { if (snapTarget != null) haptics.selection() }

    fun zoomAnchor(offset: Float, zoomFactor: Double = zoom): Float {
        val screen = lead + (playhead() * scaleFor(trackViewport, zoomFactor)).toFloat() - offset
        return if (screen in 0f..trackViewport) screen - lead else trackViewport / 2 - lead
    }
    /** The frame a zoom keeps in place: the playhead when it is in view, else the viewport's middle frame. */
    fun anchorFrame(offset: Float): Long {
        val current = scaleFor(trackViewport, model.timelineZoom)
        val playhead = playhead()
        val screen = lead + (playhead * current).toFloat() - offset
        if (screen in 0f..trackViewport) return playhead
        return max(0L, ((offset + trackViewport / 2 - lead) / max(current, 1e-9)).roundToLong())
    }
    /** One path for the buttons and the pinch. The model is the one source of truth: `setTimelineZoom` sets the clamped
     *  zoom and the leading frame that keeps the anchor in place; the view only scrolls to the dp offset that keeps the
     *  anchor exactly still (within a frame of the model's) and doesn't write the frame again. */
    fun applyZoom(next: VideoTimelineMath.Zoom, offset: Float) {
        model.setTimelineZoom(next.scale, keepingFrameAt = anchorFrame(offset))
        scrollTo(next.offset, note = false)
    }
    fun zoomBy(factor: Double) {
        // Read from the model, not this composition: a second tap may land before the header recomposes.
        val current = model.timelineZoom
        val offset = scroll.value / density
        applyZoom(VideoTimelineMath.zoom(current, factor, zoomAnchor(offset, current), offset), offset)
    }

    // Trim and move

    fun snapCandidates(excluding: Long): List<Long> {
        val out = mutableListOf(model.sequence.optLong("playhead"))
        for (track in model.tracks) for (item in track.optJSONArray("items").objects()) if (item.optLong("clip") != excluding) { out += item.optLong("start"); out += item.optLong("end") }
        return out
    }
    val snapWithin = VideoTimelineMath.snapTicks(VideoTimelineMath.SNAP_DP, scale, tpf)
    fun dragTicks(dx: Float): Long = (dx / scale).roundToLong() * tpf
    fun neighbours(clip: JSONObject, track: JSONObject): Pair<Long, Long?> {
        val others = track.optJSONArray("items").objects().filter { it.optLong("clip") != clip.optLong("clip") }
        val previous = others.filter { it.optLong("end") <= clip.optLong("start") }.maxOfOrNull { it.optLong("end") } ?: 0L
        val next = others.filter { it.optLong("start") >= clip.optLong("end") }.minOfOrNull { it.optLong("start") }
        return previous to next
    }
    /** The trim [edge] may take [delta] ticks (already snapped): the clip's media and one frame, then its neighbours. */
    fun clampTrim(clip: JSONObject, track: JSONObject, edge: VideoEdge, delta: Long): Long {
        val clamped = VideoTimelineMath.trimDelta(edge, delta, clip, tpf)
        val (previous, next) = neighbours(clip, track)
        val room = VideoTimelineMath.trimRoom(edge, clip, previous, next, timeline.ripple)
        return clamped.coerceIn(room.first, room.last)
    }
    fun trimChanged(clip: JSONObject, track: JSONObject, edge: VideoEdge, dx: Float) {
        if (model.isPlaying || clipsLocked || edit?.held == true) return
        val edgeTicks = if (edge == VideoEdge.IN) clip.optLong("start") else clip.optLong("end")
        val raw = edgeTicks + dragTicks(dx)
        val snapped = VideoTimelineMath.snap(raw, snapCandidates(clip.optLong("clip")), snapWithin)
        val delta = clampTrim(clip, track, edge, snapped - edgeTicks)
        snapTarget = if (snapped != raw && edgeTicks + delta == snapped) snapped else null
        val kind = if (edge == VideoEdge.IN) TimelineEdit.Kind.TRIM_IN else TimelineEdit.Kind.TRIM_OUT
        edit = TimelineEdit(clip.optLong("clip"), track.optLong("id"), kind, delta, edit?.revision ?: revision)
    }
    fun trimEnded(edge: VideoEdge) {
        snapTarget = null
        val done = edit ?: return
        if (done.edge != edge || done.held) return
        if (done.revision != revision || model.isPlaying || done.delta == 0L) { edit = null; return }
        edit = done.copy(held = true)
        timeline.trim(done.clip, edge, done.delta, timeline.ripple)
    }
    fun cancelLiveEdit() { if (edit?.held == false) edit = null; snapTarget = null }
    fun moveChanged(clip: JSONObject, track: JSONObject, dx: Float) {
        if (model.isPlaying || clipsLocked || edit?.held == true) return
        val start = clip.optLong("start"); val length = clip.optLong("end") - start
        val candidates = snapCandidates(clip.optLong("clip"))
        val raw = max(0L, start + dragTicks(dx))
        var moved = VideoTimelineMath.snap(raw, candidates, snapWithin)
        if (moved == raw) moved = VideoTimelineMath.snap(raw + length, candidates, snapWithin) - length
        moved = max(0L, moved)
        snapTarget = if (moved != raw) moved else null
        edit = TimelineEdit(clip.optLong("clip"), track.optLong("id"), TimelineEdit.Kind.MOVE, moved - start, edit?.revision ?: revision)
    }
    fun moveEnded(clip: JSONObject, track: JSONObject) {
        snapTarget = null
        val done = edit ?: return
        if (done.kind != TimelineEdit.Kind.MOVE || done.held) return
        if (done.revision != revision || model.isPlaying || done.delta == 0L) { edit = null; return }
        edit = done.copy(held = true)
        timeline.move(done.clip, track.optLong("id"), clip.optLong("start") + done.delta)
    }

    // Read once for the whole timeline (the snapshot's selection): rows and tiles take it as a value (B8).
    val selectedId = model.selected?.optLong("clip")
    /** What each clip tile draws, by clip id: from the project's item types, once per snapshot (B8). */
    val contents = remember(model.snapshot) { clipContents(model) }
    /** The sequence frame's aspect (width / height): each filmstrip tile's. */
    val aspect = model.frameSize.let { (w, h) -> w / h }
    Column(Modifier.then(if (scrollsTracks) Modifier.fillMaxSize() else Modifier).onSizeChanged { viewportWidth = it.width / density },
        verticalArrangement = Arrangement.spacedBy(if (scrollsTracks) 0.dp else 8.dp)) {
        VideoTimelineToolbar(model, wide, clipActions, clipsLocked, viewIdle, addMedia, chooseClipAction, zoomBy = ::zoomBy)
        // The track area (track names, ruler, clips, playhead) is a left-to-right timeline in every app language: time
        // runs to the right. Its geometry is physical inside; the toolbar above and the clip menu (VideoClipMenu) keep the
        // reading direction. In the panel only it scrolls up and down: the toolbar stays put.
        val trackArea: @Composable () -> Unit = { KeepLtr {
            Row(Modifier.fillMaxWidth()) {
                Column(Modifier.width(headerWidth.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Spacer(Modifier.height((top + rulerHeight).dp))
                    val videoCount = model.sequence.optJSONArray("video")?.length() ?: 0
                    model.tracks.forEachIndexed { index, track ->
                        val audio = index >= videoCount
                        // A video track holding only titles shows the text glyph.
                        val items = track.optJSONArray("items").objects()
                        val titles = !audio && items.isNotEmpty() && items.all { contents[it.optLong("clip")] == VideoClipContent.TITLE }
                        val kind = if (audio) VideoClipContent.AUDIO else if (titles) VideoClipContent.TITLE else VideoClipContent.VIDEO
                        val name = track.optString("name")
                        // V1, V2, A1 (verbatim, as iOS); TalkBack reads the engine's name ("Video 1").
                        Row(Modifier.height(rowHeight.dp).clearAndSetSemantics { contentDescription = name }, verticalAlignment = Alignment.CenterVertically) {
                            Icon(kind.icon, null, Modifier.size(SenkoIconSize.inline), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                            Spacer(Modifier.width(4.dp))
                            Text(if (audio) "A${index - videoCount + 1}" else "V${index + 1}", // l10n-ok: track short names, drawn verbatim
                                style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.SemiBold), maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                    }
                }
                val onPinch by rememberUpdatedState { base: Pair<Double, Float>, magnification: Double ->
                    applyZoom(VideoTimelineMath.zoom(base.first, magnification, zoomAnchor(base.second, base.first), base.second), scroll.value / density)
                }
                val pinchBase by rememberUpdatedState(zoom to scroll.value / density)
                Box(Modifier.weight(1f).horizontalScroll(scroll, flingBehavior = fling)
                    .onGloballyPositioned { coordinates ->
                        // The ruler and the head's strip of the viewport: it scrubs under a mask, points or title form.
                        val bounds = coordinates.boundsInRoot()
                        model.rulerBounds = Rect(bounds.left, bounds.top, bounds.right, bounds.top + max(48f, top + rulerHeight + 6) * density)
                    }
                    .pointerInput(viewIdle) {
                        if (!viewIdle) return@pointerInput
                        awaitEachGesture {
                            awaitFirstDown(requireUnconsumed = false)
                            var base: Pair<Double, Float>? = null
                            var magnification = 1.0
                            // Also when the gesture is cut off (idle flips): the view must page along with playback again.
                            try {
                                do {
                                    val event = awaitPointerEvent()
                                    if (event.changes.count { it.pressed } >= 2) {
                                        if (base == null) { base = pinchBase; pinching = true }
                                        magnification *= event.calculateZoom()
                                        onPinch(base, magnification)
                                        event.changes.forEach { it.consume() }
                                    }
                                } while (event.changes.any { it.pressed })
                            } finally { pinching = false }
                        }
                    }) {
                    Box(Modifier.width(contentWidth.dp)) {
                        Column(Modifier.padding(top = top.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                            Ruler(window, duration, span, scale, fps, lead, tail, contentWidth, rulerHeight.dp, viewIdle, model,
                                scrub = { frame -> scrubFrame = frame; if (model.scrub(frame)) scrubStarted = true },
                                // Released, cancelled or cut off: the playhead commits where it was dragged to, once.
                                endScrub = { frame ->
                                    scrubFrame = null
                                    // Only a drag the model never took (it was busy) seeks on release; a scrub that Play or an
                                    // edit already dropped must not stop what they started.
                                    if (!model.endScrub(frame) && !scrubStarted) model.seek(frame)
                                    scrubStarted = false
                                }) { frame -> model.seek(frame) }
                            val lower = window.first * tpf
                            val upper = (window.last + 1) * tpf
                            model.tracks.forEach { track ->
                                TrackRow(model, track, track.optLong("id") in videoTrackIds, selectedId, contents, aspect, lower until upper, edit, clipsLocked, idle, contentWidth, rowHeight.dp, lead,
                                    x = ::x, xt = ::xt, duration = duration, span = span, fps = fps, tpf = tpf, select = { timeline.select(it) },
                                    trimChanged = ::trimChanged, trimEnded = ::trimEnded, cancel = ::cancelLiveEdit, clampTrim = ::clampTrim,
                                    moveChanged = ::moveChanged, moveEnded = ::moveEnded,
                                    add = if (track.optJSONArray("items").objects().isEmpty()) VideoTimelineAdd.SLOT else VideoTimelineAdd.END,
                                    addEnabled = addEnabled && !track.optBoolean("locked"),
                                    slotWidth = min(320f, max(48f, trackViewport - lead - tail)),
                                    addMedia = { model.addMediaAtEnd(track.optLong("id"), then = addMedia) },
                                    addAtEnd = { model.addMediaAtEnd(track.optLong("id"), then = addMedia) })
                            }
                        }
                        // The in and out points over the ruler (I and O, VideoKeys): never take touches, the ruler scrubs under them.
                        VideoInOutMarks(model.inOutFrames, top, rulerHeight, ::x) { timecode(it, fps, duration) }
                        // The 2 dp ember line through the tracks (never takes touches); placed from the playhead at layout time.
                        Box(Modifier.matchParentSize()) {
                            Box(Modifier.offset { IntOffset(((x(playhead()) - 1) * density).roundToInt(), 0) }.padding(top = (top + rulerHeight).dp).width(2.dp).fillMaxHeight()
                                .background(MaterialTheme.colorScheme.primary))
                        }
                        PlayheadHead(model, ::playhead, durationFrames, ::x, top, rulerHeight, scale, viewIdle,
                            scrub = { frame -> scrubFrame = frame; if (model.scrub(frame)) scrubStarted = true },
                            endScrub = { frame ->
                                scrubFrame = null
                                if (!model.endScrub(frame) && !scrubStarted) model.seek(frame)
                                scrubStarted = false
                            })
                    }
                }
                DisposableEffect(model) { onDispose { model.rulerBounds = null } }
            }
        } }
        if (scrollsTracks) Box(Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()).padding(vertical = 8.dp)) { trackArea() }
        else trackArea()
    }
}

/** What each lane adds: the empty timeline's slot, or the "+" tile after its last clip. */
private enum class VideoTimelineAdd { SLOT, END }

/**
 * The in and out points on the ruler: a 2 dp ember flag at each (`videos.timeline.in` / `.out`, read as "In point" / "Out
 * point" with the timecode), and a 12 % ember band between them when both are set and out is after in
 * (`videos.timeline.inOut`). Nothing here takes touches. iOS twin: VideoInOutMarks (VideoKeyCommands.swift).
 */
@Composable private fun VideoInOutMarks(marks: Pair<Long?, Long?>, top: Float, height: Float, x: (Long) -> Float, timecode: (Long) -> String) {
    val (start, end) = marks
    if (start == null && end == null) return
    val ember = MaterialTheme.colorScheme.primary
    Box(Modifier.padding(top = top.dp).height(height.dp).fillMaxWidth()) {
        if (start != null && end != null && end > start) {
            Box(Modifier.offset(x = x(start).dp).width(max(1f, x(end) - x(start)).dp).fillMaxHeight()
                .background(ember.copy(alpha = 0.12f)).semantics { hideFromAccessibility() }.testTag("videos.timeline.inOut"))
        }
        @Composable fun flag(frame: Long, @androidx.annotation.StringRes title: Int, tag: String) {
            val label = stringResource(title)
            Box(Modifier.offset(x = (x(frame) - 1).dp).width(2.dp).fillMaxHeight().background(ember)
                .semantics { contentDescription = label; stateDescription = timecode(frame) }.testTag(tag))
        }
        if (start != null) flag(start, R.string.videos_choice_in_point, "videos.timeline.in")
        if (end != null) flag(end, R.string.videos_choice_out_point, "videos.timeline.out")
    }
}

/** Runs [follow] with each new playhead frame: the leaf that reads `model.frame` for paging along (B8). Not on its first
 *  composition (like iOS's `onChange`): a fresh Timeline (a recreated activity, the Production dialog, a reopen) has not
 *  measured its viewport yet, and paging along there would write a wrong leading frame over the model's. */
@Composable private fun PlayheadFollow(model: VideosModel, follow: (Long) -> Unit) {
    val frame = model.frame
    val onFrame by rememberUpdatedState(follow)
    val seen = remember { longArrayOf(frame) }
    LaunchedEffect(frame) {
        if (seen[0] == frame) return@LaunchedEffect
        seen[0] = frame
        onFrame(frame)
    }
}

/**
 * The ruler: steps land on whole seconds (or whole frames when zoomed in) at least 72 dp apart and a label's width + 12
 * (widths cached per shape and locale), ticks and labels drawn for the culling [window] only; tap or drag anywhere on it to
 * seek. TalkBack moves the playhead from its head instead.
 */
@Composable private fun Ruler(window: LongRange, duration: Long, span: Long, scale: Double, fps: Long, lead: Float, tail: Float, width: Float, height: Dp, enabled: Boolean,
                              model: VideosModel, scrub: (Long) -> Unit, endScrub: (Long) -> Unit, seek: (Long) -> Unit) {
    val measurer = rememberTextMeasurer()
    val style = MaterialTheme.typography.labelSmall.copy(fontFamily = FontFamily.Monospace)
    val densityScope = LocalDensity.current
    val locale = LocalConfiguration.current.locales[0]?.toLanguageTag().orEmpty()
    val widths = remember(measurer, style, densityScope) { VideoRulerLabelWidths { text -> with(densityScope) { measurer.measure(text, style).size.width.toDp().value } } }
    fun label(frame: Long, step: Long) = VideoTimelineMath.rulerLabel(frame, step, fps)
    // Over the laid-out span (ten seconds on an empty timeline); scrubbing below keeps the real duration.
    val step = VideoTimelineMath.rulerStep(span, fps, scale) { widths.width(it, locale) }
    val line = MaterialTheme.colorScheme.outlineVariant
    val density = densityScope.density
    fun x(frame: Long) = lead + (frame * scale).toFloat()
    // Read through state, so a new window or zoom does not restart (and silently drop) a live drag.
    val mapping by rememberUpdatedState(Triple(lead, scale, duration))
    fun frameAt(px: Float) = mapping.let { (lead, scale, duration) -> floor((px / density - lead) / scale).toLong().coerceIn(0, duration - 1) }
    val onScrub by rememberUpdatedState(scrub)
    val onEnd by rememberUpdatedState(endScrub)
    val onSeek by rememberUpdatedState(seek)
    var current by remember { mutableLongStateOf(0L) }
    // What is ready to play: the live range while playing or preparing, else the cached ranges read after the last pause
    // or edit.
    val live by model.playback.readyRange.collectAsState()
    val ready = if (model.isPlaying) listOfNotNull(live) else model.readyRanges
    Box(Modifier.width(width.dp).height(height)
        .pointerInput(enabled) { if (enabled) detectTapGestures { onSeek(frameAt(it.x)) } }
        .pointerInput(enabled) {
            if (!enabled) return@pointerInput
            // detectHorizontalDragGestures reports nothing when this block is cancelled (enabled flips while busy: an agent
            // edit, playback ending as the drag starts). The finally ends that drag too, so the scrub never stays stuck.
            var dragging = false
            try {
                detectHorizontalDragGestures(onDragStart = { dragging = true; current = frameAt(it.x); onScrub(current) },
                    onDragEnd = { dragging = false; onEnd(current) }, onDragCancel = { dragging = false; onEnd(current) }) { change, _ ->
                    change.consume()
                    val frame = frameAt(change.position.x)
                    if (frame != current) { current = frame; onScrub(frame) }
                }
            } finally { if (dragging) { dragging = false; onEnd(current) } }
        }
        // TalkBack moves the playhead from its head (`videos.timeline.playhead`).
        .semantics { hideFromAccessibility() }.testTag("videos.timeline.ruler")) {
        // The ready band behind the ruler, like a player's buffered bar.
        val visible = ready.mapNotNull { range -> val from = maxOf(range.first, window.first); val to = minOf(range.last, window.last); if (from <= to) from..to else null }
        if (ready.isNotEmpty()) {
            val band = MaterialTheme.colorScheme.primary.copy(alpha = 0.18f)
            val readyLabel = stringResource(R.string.videos_ready_to_play)
            val value = ready.joinToString(", ") { "${timecode(it.first, fps, duration)}–${timecode(it.last, fps, duration)}" }
            Box(Modifier.matchParentSize().semantics { contentDescription = readyLabel; stateDescription = value }.testTag("videos.timeline.ready")) {
                visible.forEach { range ->
                    Box(Modifier.offset(x = x(range.first).dp).width(((range.last - range.first + 1) * scale).toFloat().coerceAtLeast(2f).dp).fillMaxHeight().background(band))
                }
            }
        }
        val last = minOf(window.last, span)
        Canvas(Modifier.offset(x = x(window.first).dp).width((max(1f, x(last) - x(window.first) + 1)).dp).fillMaxHeight()) {
            // Ticks stand on the ruler's bottom edge; the labels sit above them.
            drawLine(line, Offset(0f, size.height - density / 2), Offset(size.width, size.height - density / 2), strokeWidth = density)
            val minor = (step / 4).coerceAtLeast(1)
            var tick = (window.first + minor - 1) / minor * minor
            while (tick <= last) {
                val px = ((tick - window.first) * scale).toFloat() * density
                val major = tick % step == 0L
                drawLine(line, Offset(px, size.height), Offset(px, size.height - (if (major) 10f else 5f) * density), strokeWidth = density)
                tick += minor
            }
        }
        // A label sits 4 dp right of its tick; the last one is pulled in to end inside the timeline, and dropped when that
        // would crowd the one before it.
        for (mark in VideoTimelineMath.rulerMarks(window, span, step)) {
            val text = label(mark, step)
            val labelWidth = widths.width(text, locale)
            val natural = x(mark) + 4
            val px = min(natural, x(span) + tail - labelWidth - 2)
            val isLast = mark + step > last
            if (!isLast || natural - px <= step * scale - labelWidth - 12 - 4)
                Text(text, style = style, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, softWrap = false,
                    modifier = Modifier.offset(x = max(0f, px).dp, y = 2.dp).wrapContentWidth(unbounded = true))
        }
    }
}

/** The playhead's ember head (14 × 18 at the ruler's foot, a 48 dp hit region): drag it to scrub. TalkBack adjusts it a
 *  frame at a time through the same path as the frame buttons (a title being typed ends first). */
@Composable private fun PlayheadHead(model: VideosModel, playhead: () -> Long, durationFrames: Long, x: (Long) -> Float, top: Float, rulerHeight: Float, scale: Double,
                                     idle: Boolean, scrub: (Long) -> Unit, endScrub: (Long) -> Unit) {
    val label = stringResource(R.string.videos_timeline_playhead)
    // A leaf: it reads the frame (its place, its spoken value), the timeline around it doesn't (B8).
    val shown = playhead()
    val value = stringResource(R.string.videos_timeline_frame_of, model.frame, durationFrames)
    val ember = MaterialTheme.colorScheme.primary
    val onScrub by rememberUpdatedState(scrub)
    val onEnd by rememberUpdatedState(endScrub)
    val frameScale by rememberUpdatedState(scale)
    val frames by rememberUpdatedState(durationFrames)
    val startFrame by rememberUpdatedState(model.frame)
    val height = max(48f, top + rulerHeight + 6)
    val placed = remember { arrayOfNulls<LayoutCoordinates>(1) }
    Box(Modifier.offset(x = (x(shown) - 24).dp).size(48.dp, height.dp)
        .onPlaced { placed[0] = it }
        // Not while the model works or a voice-over records (the whole timeline waits, as iOS).
        .pointerInput(idle) {
            if (!idle) return@pointerInput
            awaitEachGesture {
                val down = awaitFirstDown()
                down.consume()
                // The head follows the playhead: the finger's travel is read in root coordinates.
                fun rootX(change: PointerInputChange) = placed[0]?.takeIf { it.isAttached }?.localToRoot(change.position)?.x ?: change.position.x
                val startX = rootX(down)
                val start = startFrame
                var frame: Long? = null
                try {
                    drag(down.id) { change ->
                        change.consume()
                        val next = (start + ((rootX(change) - startX) / density / frameScale).roundToLong()).coerceIn(0, max(0L, frames - 1))
                        if (next != frame) { frame = next; onScrub(next) }
                    }
                } finally {
                    // Released, cancelled or cut off: the playhead commits where it was dragged to, once.
                    frame?.let { onEnd(it) }
                }
            }
        }
        .semantics {
            contentDescription = label; stateDescription = value
            progressBarRangeInfo = ProgressBarRangeInfo(model.frame.toFloat(), 0f..max(0L, durationFrames - 1).toFloat(), steps = 0)
            // One frame per swipe, through the frame step (a title being typed ends first).
            setProgress { target -> if (!idle) return@setProgress false; model.stepFrame(if (target > model.frame) 1L else -1L); true }
        }.testTag("videos.timeline.playhead"), contentAlignment = Alignment.TopCenter) {
        Box(Modifier.padding(top = (top + rulerHeight - 18).coerceAtLeast(0f).dp).size(14.dp, 18.dp)
            // style: exception (Document and canvas content: the playhead's head on the ruler)
            .background(ember, RoundedCornerShape(topStart = 3.dp, topEnd = 3.dp, bottomStart = 7.dp, bottomEnd = 7.dp)))
    }
}

/** What each clip tile draws, by clip id, from the project's item types (iOS twin: the timeline's `clipContents`). */
private fun clipContents(model: VideosModel): Map<Long, VideoClipContent> {
    val types = HashMap<Long, String>()
    for (media in model.media) types.putIfAbsent(media.optLong("item"), media.optString("type"))
    val videoCount = model.sequence.optJSONArray("video")?.length() ?: 0
    val out = HashMap<Long, VideoClipContent>()
    model.tracks.forEachIndexed { index, track ->
        for (clip in track.optJSONArray("items").objects()) out[clip.optLong("clip")] = VideoClipContent.of(clip, index >= videoCount, types[clip.optLong("item")])
    }
    return out
}

/** One track: its clips in the culling window (ticks [visible]), the transition chips of a video track, and the selected
 *  clip's trim grips and "+" chips. Clips show where a live trim or move puts them. */
@Composable private fun TrackRow(model: VideosModel, track: JSONObject, video: Boolean, selectedId: Long?, contents: Map<Long, VideoClipContent>, aspect: Double, visible: LongRange, edit: TimelineEdit?, editsLocked: Boolean, idle: Boolean,
                                 contentWidth: Float, rowHeight: Dp, lead: Float, x: (Long) -> Float, xt: (Long) -> Float, duration: Long, span: Long, fps: Long, tpf: Long,
                                 select: (Long) -> Unit, trimChanged: (JSONObject, JSONObject, VideoEdge, Float) -> Unit, trimEnded: (VideoEdge) -> Unit, cancel: () -> Unit,
                                 clampTrim: (JSONObject, JSONObject, VideoEdge, Long) -> Long,
                                 moveChanged: (JSONObject, JSONObject, Float) -> Unit, moveEnded: (JSONObject, JSONObject) -> Unit,
                                 add: VideoTimelineAdd?, addEnabled: Boolean, slotWidth: Float, addMedia: () -> Unit, addAtEnd: () -> Unit) {
    val timeline = model.timeline
    val trackId = track.optLong("id")
    val addTagSuffix = if (trackId == model.sequence.optJSONArray("video").objects().firstOrNull()?.optLong("id")) "" else ".$trackId"
    val clips = track.optJSONArray("items").objects()
    if (BuildConfig.DEBUG) VideoTimelineProbe.rowBuilds++
    val live = edit?.takeIf { it.track == trackId }
    val spans = VideoTimelineMath.shownSpans(clips, live, timeline.ripple)
    val items = clips.zip(spans).filter { (_, at) -> at.first < visible.last + 1 && at.second > visible.first }
    Box(Modifier.width(contentWidth.dp).height(rowHeight)) {
        // style: exception (Document and canvas content: the track lane's band)
        Box(Modifier.offset(x = lead.dp).width(max(1f, x(span) - lead).dp).fillMaxHeight().clip(RoundedCornerShape(8.dp)).background(MaterialTheme.colorScheme.surfaceContainerLow))
        for ((clip, at) in items) key(clip.optLong("clip")) {
            ClipTile(model, clip, track, at, visible, clip.optLong("clip") == selectedId, contents[clip.optLong("clip")] ?: if (video) VideoClipContent.VIDEO else VideoClipContent.AUDIO,
                aspect, edit, editsLocked, idle, rowHeight, xt, fps, duration, select, moveChanged, moveEnded, cancel)
        }
        if (video) TransitionChips(model, track, visible, edit, editsLocked || !idle, rowHeight, xt, tpf)
        val selected = items.firstOrNull { it.first.optLong("clip") == selectedId }
        if (selected != null && !editsLocked) {
            val (clip, at) = selected
            for (edge in VideoEdge.entries) {
                val ticks = if (edge == VideoEdge.IN) at.first else at.second
                if (ticks in visible || ticks == visible.last + 1) key(edge) {
                    TrimGrip(model, clip, track, edge, xt(ticks), xt(ticks + tpf) - xt(ticks), rowHeight, tpf, idle, select, trimChanged, trimEnded, cancel, clampTrim)
                }
            }
            if (video && edit == null) AddTransitionChips(model, clip, track, rowHeight, xt, idle)
        }
        when (add) {
            VideoTimelineAdd.SLOT -> AddMediaSlot(lead, slotWidth, rowHeight, addEnabled, addMedia, addTagSuffix, track.optString("name"))
            // After the last clip where it is drawn now (a live trim or move carries it along), while that end is in view.
            VideoTimelineAdd.END -> spans.maxOfOrNull { it.second }?.takeIf { it in visible.first..(visible.last + 1) }?.let { end ->
                AddEndTile(xt(end) + VideoTimelineMath.ADD_END_OFFSET, rowHeight, addEnabled, addAtEnd, addTagSuffix, track.optString("name"))
            }
            null -> {}
        }
    }
}

/** A dashed rounded outline of [width] in [color] ([on] / [off] dashes), drawn over what is behind it. */
private fun Modifier.dashedOutline(color: Color, width: Dp, radius: Dp, on: Dp, off: Dp): Modifier = drawBehind {
    val stroke = width.toPx()
    drawRoundRect(color, topLeft = Offset(stroke / 2, stroke / 2), size = Size(size.width - stroke, size.height - stroke),
        cornerRadius = CornerRadius(radius.toPx()), style = Stroke(stroke, pathEffect = PathEffect.dashPathEffect(floatArrayOf(on.toPx(), off.toPx()))))
}

/** The empty timeline's dashed ember slot from frame 0 ([lead]), at most 320 dp wide and 10 dp shorter than its lane:
 *  "Add media", and where it comes from when the slot has room for that line. It opens Media, as "+ Media" does; the whole
 *  lane height takes touches. */
@Composable private fun AddMediaSlot(lead: Float, width: Float, rowHeight: Dp, enabled: Boolean, onClick: () -> Unit, tagSuffix: String, trackName: String) {
    val ember = MaterialTheme.colorScheme.primary
    val label = stringResource(R.string.videos_form_add_media)
    val sources = stringResource(R.string.videos_timeline_add_media_sources)
    val titleStyle = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.SemiBold)
    val sourcesStyle = MaterialTheme.typography.labelSmall
    val slotHeight = (rowHeight - 10.dp).coerceAtLeast(1.dp)
    val measurer = rememberTextMeasurer()
    val densityScope = LocalDensity.current
    // The second line shows when both lines fit the slot whole (12 dp padding each side, a 20 dp icon and 8 dp beside it).
    val both = remember(label, sources, titleStyle, sourcesStyle, densityScope, width, slotHeight) {
        with(densityScope) {
            val title = measurer.measure(label, titleStyle).size
            val line = measurer.measure(sources, sourcesStyle).size
            maxOf(title.width, line.width).toDp().value + 12 * 2 + 20 + 8 <= width && (title.height + line.height).toDp() + 4.dp <= slotHeight
        }
    }
    // style: exception (Document and canvas content: a clip-sized tile in the lane, drawn as the clips are)
    val shape = RoundedCornerShape(8.dp)
    Box(Modifier.offset(x = lead.dp).width(width.dp).height(rowHeight).clickable(enabled = enabled, role = Role.Button, onClick = onClick)
        .semantics { stateDescription = trackName }.testTag("videos.timeline.addSlot$tagSuffix"), contentAlignment = Alignment.CenterStart) {
        Row(Modifier.fillMaxWidth().height(slotHeight).alpha(if (enabled) 1f else 0.45f).background(ember.copy(alpha = 0.08f), shape)
            .dashedOutline(ember, 1.5.dp, 8.dp, 6.dp, 4.dp).padding(horizontal = 12.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Icon(Icons.Outlined.Add, null, Modifier.size(SenkoIconSize.control), tint = ember)
            Column(verticalArrangement = Arrangement.spacedBy(1.dp)) {
                Text(label, style = titleStyle, color = ember, maxLines = 1, overflow = TextOverflow.Ellipsis)
                if (both) Text(sources, style = sourcesStyle, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1)
            }
        }
    }
}

/** The dashed 30 dp "+" after the track's last clip, in a 48 dp target starting [x]: past a selected last
 *  clip's Out grip ([VideoTimelineMath.ADD_END_OFFSET]), so both keep their whole targets. The playhead goes to the
 *  track's end, then Media opens. */
@Composable private fun AddEndTile(x: Float, rowHeight: Dp, enabled: Boolean, onClick: () -> Unit, tagSuffix: String, trackName: String) {
    val label = stringResource(R.string.videos_timeline_add_media_end)
    val tint = MaterialTheme.colorScheme.onSurfaceVariant
    com.usesenko.app.ui.editor.EditorTip(label) { tip ->
        Box(Modifier.zIndex(3f).offset(x = x.dp).size(VideoTimelineMath.ADD_END_HIT.dp, rowHeight).then(tip)
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
            .semantics { contentDescription = label; stateDescription = trackName }.testTag("videos.timeline.addEnd$tagSuffix"), contentAlignment = Alignment.Center) {
            // The glyph is a fixed 16 dp, so it stays inside the tile at every text size.
            Box(Modifier.alpha(if (enabled) 1f else 0.45f).size(30.dp, (rowHeight - 10.dp).coerceAtLeast(1.dp))
                .dashedOutline(tint, 1.5.dp, 7.dp, 4.dp, 3.dp), contentAlignment = Alignment.Center) {
                Icon(Icons.Outlined.Add, null, Modifier.size(SenkoIconSize.inline), tint = tint)
            }
        }
    }
}

/** A clip: what it holds ([content]: a filmstrip, a plum title, olive audio with its waveform) inset 4 dp in its lane, its name
 *  on a paper chip, a 2 dp ember outline when selected, moving or its menu is open; a tap selects it (TalkBack's activation too); held 0.35 s, it follows the finger and
 *  lands with one `timeline.move`; held and lifted in place, it opens its menu (TalkBack: the same custom actions). A pan
 *  that starts on it still scrolls the timeline (the hold fails once the finger moves first). */
@Composable private fun ClipTile(model: VideosModel, clip: JSONObject, track: JSONObject, at: Pair<Long, Long>, visible: LongRange, selected: Boolean, content: VideoClipContent,
                                 aspect: Double, edit: TimelineEdit?,
                                 editsLocked: Boolean, idle: Boolean, rowHeight: Dp, xt: (Long) -> Float, fps: Long, duration: Long, select: (Long) -> Unit,
                                 moveChanged: (JSONObject, JSONObject, Float) -> Unit, moveEnded: (JSONObject, JSONObject) -> Unit, cancel: () -> Unit) {
    val resources = LocalContext.current.resources
    val id = clip.optLong("clip")
    val drawStart = max(at.first, visible.first)
    val drawEnd = min(at.second, visible.last + 1)
    val moving = edit?.clip == id && edit.kind == TimelineEdit.Kind.MOVE
    val ember = MaterialTheme.colorScheme.primary
    // style: exception (Document and canvas content: a clip tile's touch shape in its lane)
    val shape = RoundedCornerShape(8.dp)
    /** The drawn tile: inset 4 dp in its lane, radius 7 (the boards). The whole lane height still takes touches. */
    // style: exception (Document and canvas content: a clip tile's drawn shape (the boards' radius 7))
    val tileShape = RoundedCornerShape(7.dp)
    val outlined = selected || moving || model.timeline.menu == VideoClipMenuTarget(id, preview = false)
    /** Device pixels a dp: the filmstrip's read height. */
    val pixelsPerDp = LocalDensity.current.density
    val current by rememberUpdatedState(clip to track)
    val onMove by rememberUpdatedState(moveChanged)
    val onMoveEnd by rememberUpdatedState(moveEnded)
    val onCancel by rememberUpdatedState(cancel)
    val placed = remember { arrayOfNulls<LayoutCoordinates>(1) }
    // Remembered: a new configuration on each recomposition would reset the gesture under the finger.
    val base = LocalViewConfiguration.current
    val hold = remember(base) { HoldConfiguration(base) }
    CompositionLocalProvider(LocalViewConfiguration provides hold) {
        Surface(onClick = { select(id) }, enabled = idle && !editsLocked,
            modifier = Modifier.zIndex(if (moving) 2f else 0f).offset(x = (xt(drawStart) + 1).dp).width(max(12f, xt(drawEnd) - xt(drawStart) - 2).dp).height(rowHeight)
                .onPlaced { placed[0] = it }
                .pointerInput(id, idle, editsLocked) {
                    if (!idle || editsLocked) return@pointerInput
                    // Hold, then drag: the finger's travel in root coordinates (the tile itself moves with it). The move
                    // starts once the finger has gone 8 dp; lifted before that, the hold opens the clip's menu instead.
                    awaitEachGesture {
                        val down = awaitFirstDown(requireUnconsumed = false)
                        val held = awaitLongPressOrCancellation(down.id) ?: return@awaitEachGesture
                        fun root(change: PointerInputChange) = placed[0]?.takeIf { it.isAttached }?.localToRoot(change.position) ?: change.position
                        val start = root(held)
                        var travelled = false
                        // The Initial pass: the tile's own click (inside this modifier) never sees the lift of a hold, so a
                        // still lift opens the menu rather than selecting.
                        val ended = try {
                            var lifted: Boolean? = null
                            while (lifted == null) {
                                val change = awaitPointerEvent(PointerEventPass.Initial).changes.firstOrNull { it.id == held.id }
                                when {
                                    change == null -> lifted = false
                                    !change.pressed -> { change.consume(); lifted = true }
                                    change.positionChanged() -> {
                                        change.consume()
                                        val now = root(change)
                                        if (!travelled && (now - start).getDistance() >= VideoHoldSlop.DP * density) travelled = true
                                        if (travelled) onMove(current.first, current.second, (now.x - start.x) / density)
                                    }
                                }
                            }
                            lifted
                        } catch (e: kotlinx.coroutines.CancellationException) { onCancel(); throw e }
                        when {
                            ended && travelled -> onMoveEnd(current.first, current.second)
                            // The menu opens at the finger: its anchor sits at the tile's top-left (N4), where the press is measured.
                            ended -> { onCancel(); model.timeline.openMenu(id, preview = false, DpOffset(held.position.x.toDp(), held.position.y.toDp())) }
                            else -> onCancel()
                        }
                    }
                }
                .semantics {
                    if (!editsLocked) clipMenuActions(model, VideoClipRef(id, track.optLong("id"), clip.optLong("start"), clip.optLong("end"))) { resources.getString(it) }
                    stateDescription = resources.getString(if (selected) R.string.videos_timeline_selected else R.string.videos_timeline_not_selected)
                    contentDescription = resources.getString(R.string.videos_timeline_clip, clip.mediaName(), timecode(clip.optLong("startFrame"), fps, duration),
                        clip.optLong("durationFrames").let { resources.getQuantityString(R.plurals.videos_frames_count, it.coerceIn(0, Int.MAX_VALUE.toLong()).toInt(), it) })
                }.testTag("videos.timeline.clip.$id"),
            color = Color.Transparent, shape = shape) {
            Box {
                // From the snapshot's place, so a live trim or move stretches the tiles and peaks rather than reading them again.
                val shownStart = max(clip.optLong("start"), visible.first)
                val shownEnd = max(shownStart, min(clip.optLong("end"), visible.last + 1))
                val fullWidth = xt(clip.optLong("end")) - xt(clip.optLong("start"))
                Box(Modifier.fillMaxSize().padding(vertical = 4.dp).shadow(if (moving) 6.dp else 0.dp, tileShape).clip(tileShape).background(VideoClipColors.fill(content))
                    // Its long-press menu is open: an ember outline says which clip the menu acts on (nothing is selected).
                    // style: exception (Document and canvas content: a clip tile's outline (ember when selected or its menu is open))
                    .border(if (outlined) BorderStroke(2.dp, ember) else BorderStroke(0.5.dp, MaterialTheme.colorScheme.outlineVariant), tileShape)) {
                    when (content) {
                        VideoClipContent.VIDEO -> VideoGatedFilmstrip(model, clip,
                            VideoTimelineMath.filmstripRequest(clip, fullWidth, rowHeight.value, aspect, shownStart, shownEnd, pixelsPerDp), shownStart, shownEnd)
                        VideoClipContent.TITLE -> {}
                        VideoClipContent.AUDIO -> ClipWaveform(model, VideoTimelineMath.waveformRequests(clip, fullWidth, model.snapshot.optString("version"), shownStart, shownEnd),
                            shownStart, shownEnd, VideoClipColors.waveform, Modifier.align(Alignment.BottomStart).padding(bottom = 3.dp))
                    }
                    // The name on a paper scrim at top leading.
                    Text(clip.mediaName(), maxLines = 1, overflow = TextOverflow.Ellipsis, color = MaterialTheme.colorScheme.onSurface,
                        style = MaterialTheme.typography.labelSmall.copy(fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium),
                        // style: exception (Document and canvas content: the clip's name on its scrim over the filmstrip)
                        modifier = Modifier.padding(4.dp).background(VideoClipColors.scrim, RoundedCornerShape(4.dp)).padding(horizontal = 5.dp, vertical = 1.dp))
                }
                // The long-press menu: a sibling of the tile's Column at its top-left, so the press point (tile coordinates)
                // is where it opens, not below the name and waveform (N4).
                Box(Modifier.align(Alignment.TopStart)) { VideoClipMenu(model, VideoClipMenuTarget(id, preview = false)) }
            }
        }
    }
}

/** A 12 dp ember grip inside the clip at [edge], with a 48 dp hit region centred on the edge that owns its whole column:
 *  drag to trim (one `timeline.trim` on release); a tap on a grip whose cut has a transition opens it (a narrow chip sits
 *  under the grip), and any other tap on the half over a neighbouring clip selects that clip ([perFrame] dp a frame).
 *  TalkBack trims one frame per swipe, within the clip's room. */
@Composable private fun TrimGrip(model: VideosModel, clip: JSONObject, track: JSONObject, edge: VideoEdge, x: Float, perFrame: Float, rowHeight: Dp, tpf: Long, idle: Boolean,
                                 select: (Long) -> Unit, trimChanged: (JSONObject, JSONObject, VideoEdge, Float) -> Unit, trimEnded: (VideoEdge) -> Unit, cancel: () -> Unit,
                                 clampTrim: (JSONObject, JSONObject, VideoEdge, Long) -> Long) {
    val timeline = model.timeline
    val label = stringResource(if (edge == VideoEdge.IN) R.string.videos_timeline_trim_start else R.string.videos_timeline_trim_end)
    val current by rememberUpdatedState(clip to track)
    val onTrim by rememberUpdatedState(trimChanged)
    val onEnd by rememberUpdatedState(trimEnded)
    val onCancel by rememberUpdatedState(cancel)
    val onSelect by rememberUpdatedState(select)
    val scale by rememberUpdatedState(perFrame)
    val placed = remember { arrayOfNulls<LayoutCoordinates>(1) }
    val clipId = clip.optLong("clip")
    val frames = clip.optLong("durationFrames")
    val length = LocalContext.current.resources.getQuantityString(R.plurals.videos_frames_count, frames.coerceIn(0, Int.MAX_VALUE.toLong()).toInt(), frames)
    Box(Modifier.zIndex(5f).offset(x = (x - 24).dp).size(48.dp, rowHeight)
        .onPlaced { placed[0] = it }
        .pointerInput(clipId, edge, idle) {
            if (!idle) return@pointerInput
            awaitEachGesture {
                val down = awaitFirstDown()
                down.consume()
                fun rootX(change: PointerInputChange) = placed[0]?.takeIf { it.isAttached }?.localToRoot(change.position)?.x ?: change.position.x
                val startX = rootX(down)
                var moved = false
                val ended = try {
                    drag(down.id) { change ->
                        change.consume()
                        val dx = rootX(change) - startX
                        if (abs(dx) > viewConfiguration.touchSlop) moved = true
                        if (moved) onTrim(current.first, current.second, edge, dx / density)
                    }
                } catch (e: kotlinx.coroutines.CancellationException) { onCancel(); throw e }
                when {
                    !ended -> onCancel()
                    moved -> onEnd(edge)
                    // A tap: the transition at this cut, if any (the grip covers a narrow chip); else the clip under the
                    // half of the column that lies outside this one.
                    else -> {
                        val (c, t) = current
                        val target = timeline.targetAt(c.optLong("clip"), edge)
                        if (target != null) model.titles.afterSettling { timeline.openPanel(target) }
                        else if (scale > 0f) {
                            val cut = if (edge == VideoEdge.IN) c.optLong("start") else c.optLong("end")
                            val ticks = cut + ((down.position.x / density - VideoTimelineMath.GRIP_REACH) / scale * tpf).toLong()
                            VideoTimelineMath.clipBeside(c, edge, ticks, t)?.let { onSelect(it.optLong("clip")) }
                        }
                    }
                }
            }
        }
        .semantics {
            contentDescription = label
            // The clip's length, not the adjustable's percentage.
            stateDescription = length
            progressBarRangeInfo = ProgressBarRangeInfo(0f, -1f..1f, steps = 1)
            // One frame later (forward) or earlier, one command, within the clip's media and its neighbours.
            setProgress { target ->
                if (!idle) return@setProgress false
                val (c, t) = current
                val delta = clampTrim(c, t, edge, (if (target > 0f) 1 else -1) * tpf)
                timeline.trim(c.optLong("clip"), edge, delta, timeline.ripple)
                true
            }
        }.testTag("videos.timeline.trim.${edge.id}"), contentAlignment = Alignment.Center) {
        Box(Modifier.offset(x = if (edge == VideoEdge.IN) 7.dp else (-7).dp).size(12.dp, rowHeight - 6.dp)
            // style: exception (Document and canvas content: a trim handle on the clip's edge)
            .background(MaterialTheme.colorScheme.primary, RoundedCornerShape(4.dp)), contentAlignment = Alignment.Center) {
            Box(Modifier.size(2.dp, minOf(18.dp, rowHeight / 3)).background(MaterialTheme.colorScheme.surface, CircleShape))
        }
    }
}

/** Each transition on a video track: a chip across its span (at least 24 dp) with its type's icon at the foot of the row;
 *  a tap opens the Transition panel, a hold shows its name. Chips touching the clip being trimmed or moved step aside
 *  until it lands. */
@Composable private fun TransitionChips(model: VideosModel, track: JSONObject, visible: LongRange, edit: TimelineEdit?, editsLocked: Boolean, rowHeight: Dp,
                                        xt: (Long) -> Float, tpf: Long) {
    val timeline = model.timeline
    val resources = LocalContext.current.resources
    val ember = MaterialTheme.colorScheme.primary
    val paper = MaterialTheme.colorScheme.surface
    for (chip in track.optJSONArray("transitions").objects()) {
        val start = chip.optLong("start"); val end = start + chip.optLong("duration")
        val touched = edit != null && (chip.optLong("from", -1) == edit.clip || chip.optLong("to", -1) == edit.clip)
        if (touched || start >= visible.last + 1 || end <= visible.first) continue
        val id = chip.optLong("id")
        key(id) {
            val left = xt(start); val right = xt(end)
            val width = max(24f, right - left)
            val hit = max(48f, width)
            val definition = model.effectDefinition(chip.optString("effect"))
            val name = videoEffectText(definition.optString("name").ifEmpty { chip.optString("effect") }, VideoEffectRole.NAME)
            val frames = chip.optLong("duration") / tpf
            val description = "$name, ${resources.getQuantityString(R.plurals.videos_frames_count, frames.coerceIn(0, Int.MAX_VALUE.toLong()).toInt(), frames)}" // l10n-ok: joins two translated parts
            com.usesenko.app.ui.editor.EditorTip(name) { tip ->
                Box(Modifier.zIndex(4f).offset(x = ((left + right) / 2 - hit / 2).dp, y = rowHeight / 2).size(hit.dp, rowHeight / 2)
                    .then(tip)
                    .clickable(enabled = !editsLocked, role = Role.Button) { model.titles.afterSettling { timeline.openPanel(timeline.target(chip, track.optLong("id"))) } }
                    .semantics { contentDescription = description }.testTag("videos.timeline.transition.$id"), contentAlignment = Alignment.BottomCenter) {
                    // style: exception (Document and canvas content: a transition's chip between two clips on the timeline)
                    Box(Modifier.padding(bottom = 3.dp).size(width.dp, 22.dp).background(paper, CircleShape).border(1.5.dp, ember, CircleShape),
                        contentAlignment = Alignment.Center) {
                        Icon(VideoTransitionStyle.icon(chip.optString("effect"), definition.optString("folder")), null, Modifier.size(SenkoIconSize.inline), tint = ember)
                    }
                }
            }
        }
    }
}

/** "+" at the selected clip's cuts that join another clip and have no transition yet: applies the default one, then opens
 *  its panel. It sits past the grip's 48 dp column, over the clip it would join, at the foot of the row, and takes taps
 *  only on its capsule and 4 dp either side ([VideoTimelineMath.ADD_TRANSITION_TARGET]). */
@Composable private fun AddTransitionChips(model: VideosModel, clip: JSONObject, track: JSONObject, rowHeight: Dp, xt: (Long) -> Float, idle: Boolean) {
    val timeline = model.timeline
    val label = stringResource(R.string.videos_timeline_add_transition)
    val items = track.optJSONArray("items").objects()
    val transitions = track.optJSONArray("transitions").objects()
    val id = clip.optLong("clip")
    for (edge in VideoEdge.entries) {
        val cut = if (edge == VideoEdge.IN) clip.optLong("start") else clip.optLong("end")
        val joins = items.any { it.optLong("clip") != id && (if (edge == VideoEdge.IN) it.optLong("end") == cut else it.optLong("start") == cut) }
        val taken = transitions.any { it.optLong(if (edge == VideoEdge.IN) "to" else "from", -1) == id }
        if (!joins || taken) continue
        key(edge) {
            com.usesenko.app.ui.editor.EditorTip(label) { tip ->
                // The capsule keeps its place (centred 48 dp from the cut).
                val target = VideoTimelineMath.ADD_TRANSITION_TARGET
                val left = if (edge == VideoEdge.OUT) xt(cut) + 48 - target / 2 else xt(cut) - 48 - target / 2
                Box(Modifier.zIndex(4f).offset(x = left.dp, y = rowHeight / 2).size(target.dp, rowHeight / 2).then(tip)
                    .clickable(enabled = idle, role = Role.Button) { timeline.applyTransition(id, edge) }
                    .semantics { contentDescription = label }.testTag("videos.timeline.addTransition.${edge.id}"), contentAlignment = Alignment.BottomCenter) {
                    Box(Modifier.padding(bottom = 3.dp).size(24.dp, 22.dp).background(MaterialTheme.colorScheme.primary, CircleShape), contentAlignment = Alignment.Center) {
                        Icon(Icons.Outlined.Add, null, Modifier.size(SenkoIconSize.inline), tint = MaterialTheme.colorScheme.onPrimary)
                    }
                }
            }
        }
    }
}

/** A clip's peaks, read through the model's cache once per clip, zoom bucket, segment and project version (never per
 *  scroll step, nor when the tile scrolls out and back), then the culled window [start]..[end] (ticks) drawn across the tile, each peak at its time ([VideoTimelineMath.waveformBars]). */
@Composable private fun ClipWaveform(model: VideosModel, requests: List<VideoWaveformRequest>, start: Long, end: Long, color: Color, modifier: Modifier = Modifier) {
    // The segments read, each with its request (the slice maps through those until the next reads land).
    var loaded by remember { mutableStateOf(emptyList<Pair<VideoWaveformRequest, List<Float>>>()) }
    LaunchedEffect(requests) { loaded = requests.map { it to model.waveforms.peaks(it) } }
    Canvas(modifier.fillMaxWidth().height(20.dp)) {
        // Each peak at its own time: segments with different peak counts keep their own widths.
        VideoTimelineMath.waveformBars(loaded, start, end).forEach { bar ->
            val px = ((bar.start + bar.end) / 2 * size.width).toFloat()
            val half = bar.peak.coerceIn(0f, 1f) * size.height / 2
            drawLine(color, Offset(px, size.height / 2 - half), Offset(px, size.height / 2 + half), strokeWidth = ((bar.end - bar.start) * size.width).toFloat().coerceAtLeast(1f))
        }
    }
}
