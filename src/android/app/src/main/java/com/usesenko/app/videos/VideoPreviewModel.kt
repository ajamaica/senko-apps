package com.usesenko.app.videos

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.roundToLong
import kotlin.math.sin

/**
 * One item the adapter's `overlays` host op lists (top-most first): a graphic layer (`kind` "layer") or a clip box
 * (`kind` "clip"). Points are sequence pixels; `position` is in the `parent` space (canvas px for a layer, sequence px
 * for a clip) and `pivot = parent · position`, where scale and rotation turn. See src/shared/core/videos/src/overlays.rs.
 * iOS twin: `VideoOverlayItem` (VideoPreviewModel.swift).
 */
data class VideoOverlayItem(
    val kind: String,
    val clip: Long,
    val track: String,
    val quad: List<Offset>,
    val matrix: VideoAffine,
    val parent: VideoAffine,
    val pivot: Offset,
    val position: Offset,
    val anchor: Offset,
    val scale: Double,
    val scaleWidth: Double,
    val rotation: Double,
    val animated: Animated,
    val path: List<Offset>,
    // Layers only.
    val layer: Int?,
    val effectIndex: Int?,
    val name: String?,
    val text: String?,
    /** A pinned or rolling layer: the box shows, but it takes no move, scale or rotate. */
    val locked: Boolean,
    // Clips only.
    val sourceSize: List<Double>?,
    /** An adjustment layer: left out of hit testing (its box covers what is under it). */
    val adjustment: Boolean,
) {
    data class Animated(val position: Boolean = false, val scale: Boolean = false, val rotation: Boolean = false)

    val isLayer: Boolean get() = kind == "layer"
    val target: VideoPreviewTarget get() = if (isLayer) VideoPreviewTarget.Layer(clip, layer ?: 0) else VideoPreviewTarget.Clip(clip)

    companion object {
        private fun JSONArray?.numbers(): List<Double> = if (this == null) emptyList() else (0 until length()).map { optDouble(it) }
        private fun JSONArray?.point(): Offset = numbers().let { if (it.size >= 2) Offset(it[0].toFloat(), it[1].toFloat()) else Offset.Zero }
        private fun JSONArray?.points(): List<Offset> = if (this == null) emptyList() else (0 until length()).map { optJSONArray(it).point() }
        private fun JSONObject.optText(key: String): String? = if (has(key) && !isNull(key)) optString(key) else null
        private fun JSONObject.optIntOrNull(key: String): Int? = if (has(key) && !isNull(key)) getInt(key) else null

        /** Reads one item of the op's `items`; throws when a required field is missing. */
        fun from(json: JSONObject): VideoOverlayItem {
            val scale = json.optDouble("scale", 100.0)
            val animated = json.optJSONObject("animated")
            return VideoOverlayItem(
                kind = json.getString("kind"), clip = json.getLong("clip"), track = json.optString("track"),
                quad = json.getJSONArray("quad").points(),
                matrix = VideoAffine(json.optJSONArray("matrix").numbers()), parent = VideoAffine(json.optJSONArray("parent").numbers()),
                pivot = json.getJSONArray("pivot").point(), position = json.getJSONArray("position").point(),
                anchor = json.optJSONArray("anchor").point(),
                scale = scale, scaleWidth = json.optDouble("scaleWidth", scale), rotation = json.optDouble("rotation", 0.0),
                animated = Animated(animated?.optBoolean("position") == true, animated?.optBoolean("scale") == true, animated?.optBoolean("rotation") == true),
                path = json.optJSONArray("path").points(),
                layer = json.optIntOrNull("layer"), effectIndex = json.optIntOrNull("effectIndex"), name = json.optText("name"), text = json.optText("text"),
                locked = json.optBoolean("locked", false),
                sourceSize = json.optJSONArray("sourceSize")?.numbers(), adjustment = json.optBoolean("adjustment", false),
            )
        }
    }
}

/** What the on-preview tool edits: a graphic layer, a clip's Motion, a mask (Mask controls) or an effect's point
 *  parameters (Effect controls; [Point.param] is the focused one). */
sealed interface VideoPreviewTarget {
    val clip: Long

    data class Layer(override val clip: Long, val layer: Int) : VideoPreviewTarget
    data class Clip(override val clip: Long) : VideoPreviewTarget
    data class Mask(override val clip: Long, val effect: Int, val mask: Int) : VideoPreviewTarget
    data class Point(override val clip: Long, val effect: Int, val param: String) : VideoPreviewTarget

    /** A mask or an effect point: drawn and edited through its clip's matrix, in source pixels (VideoPreviewShapes.kt). */
    val isShape: Boolean get() = this is Mask || this is Point

    fun matches(item: VideoOverlayItem): Boolean = when (this) {
        is Layer -> item.isLayer && item.clip == clip && item.layer == layer
        is Clip -> !item.isLayer && item.clip == clip
        is Mask, is Point -> false
    }
}

/** The property a preview gesture edits ([wire] is also the engine parameter name). */
enum class VideoTransformKind(val wire: String) { Position("position"), Scale("scale"), Rotation("rotation") }

sealed interface VideoTransformValue {
    data class Point(val value: Offset) : VideoTransformValue
    data class Number(val value: Double) : VideoTransformValue
}

/** A preview gesture in progress: only the outline moves ([quad], sequence px); release commits [value] once. */
data class VideoPreviewDrag(
    val item: VideoOverlayItem,
    val kind: VideoTransformKind,
    /** The revision the overlays were read at: any other revision on release cancels the gesture. */
    val revision: String?,
    val start: Offset,
    val last: Offset,
    /** The unwrapped running rotation (VideoPreviewGeometry.rotationStep's contract). */
    val rotationTotal: Double = 0.0,
    val quad: List<Offset>,
    val value: VideoTransformValue,
    val guides: List<VideoGuide> = emptyList(),
)

/** One touch on the monitor: a tap until it moves past [VideoPreviewModel.TAP_SLOP], then (maybe) a drag. */
data class VideoPreviewTouch(
    val start: Offset,
    /** When the finger went down (the model's clock, ms): a still touch held [VideoPreviewModel.HOLD_MILLIS] is a hold. */
    val at: Long = 0,
    val moved: Boolean = false,
    /** Playback started or the project changed under the gesture: the rest of this touch does nothing. */
    val cancelled: Boolean = false,
)

/** The revisions the model's own commands produced, as one unbroken run `from..to`: the engine counts one revision per
 *  command, so a command that moved the revision by exactly one was the model's alone. A gesture computed at any revision
 *  of the run still stands at its end (N2, N3); anything else (the agent's edit) breaks the run. iOS twin:
 *  `VideoOwnRevisions` (VideoPreviewModel.swift).
 *
 *  The engine contract this rests on (`src/shared/core/videos/src/workspace.rs`): `Workspace::execute` moves the revision
 *  by exactly one per command, `Workspace::open` starts it at 1 (so the run is cleared on every open, create and close:
 *  [VideoPreviewModel.reset]), and a job finishing (`poll_jobs`) or a History jump bumps it without a noted command, which
 *  breaks the run: a gesture across one drops (the safe direction). */
class VideoOwnRevisions {
    var from: Long? = null; private set
    var to: Long? = null; private set
    /** The model's own command took the project from [before] to [after]. */
    fun note(before: String?, after: String?) {
        val b = before?.toLongOrNull() ?: return
        val a = after?.toLongOrNull() ?: return
        if (a != b + 1) return
        if (to == b && from != null) to = a else { from = b; to = a }
    }
    /** A value computed at [revision] still stands at [current]: the same revision, or one inside the run when the run ends
     *  at [current] (only the model's own commands moved it since). */
    fun stands(revision: String?, current: String?): Boolean {
        if (revision == current) return true
        val r = revision?.toLongOrNull() ?: return false
        val c = current?.toLongOrNull() ?: return false
        val first = from ?: return false
        val last = to ?: return false
        return r in first..last && last == c
    }
    fun clear() { from = null; to = null }
}

/** The outline a committed gesture left, kept until the overlays of the next revision arrive. */
data class VideoPreviewHeld(val target: VideoPreviewTarget, val quad: List<Offset>, val revision: String?)

data class VideoOverlayKey(val revision: String?, val time: Long)

/** The size chip's reading: the outline's `W × H px`, the scale while scaling, the angle while rotating. */
sealed interface VideoPreviewChip {
    data class Dimensions(val width: Int, val height: Int) : VideoPreviewChip
    data class Percent(val value: Double) : VideoPreviewChip
    data class Degrees(val value: Double) : VideoPreviewChip
}

/** What the preview tools need from the editor (VideosModel); a unit test swaps in a recorder. */
interface VideoPreviewHost {
    val snapshot: JSONObject
    val isPlaying: Boolean
    /** The eyedropper is armed: the monitor's taps are its. */
    val sampling: Boolean
    /** The ruler or the playhead head is dragged, or its small frame still shows: the picture isn't the playhead's still. */
    val scrubbing: Boolean get() = false
    val busy: Boolean
    val ticksPerFrame: Long
    /** Host op `overlays` at [time] (ticks): the reply's JSON text. Runs on the engine's worker. */
    suspend fun overlays(time: Long): String
    /** Runs the steps once a title being typed is written and the model is free (one step: `run`, several: `runAll`). */
    fun runSteps(steps: List<Pair<String, JSONObject>>)
    /** [runSteps] for a gesture's commit computed at [revision]: dropped when another edit lands first; [done] gets whether
     *  it landed (false: the held outline is put back). */
    fun runCommit(steps: List<Pair<String, JSONObject>>, revision: String?, done: (landed: Boolean) -> Unit) { runSteps(steps); done(true) }
    fun togglePlay()
    /** A hold lifted in place on the selected item: its clip's long-press menu (false when it can't open now). */
    fun openClipMenu(clip: Long): Boolean = false
}

/**
 * The paused preview's on-picture tool (V3): overlays at the playhead, selection by tap, move / scale / rotate by drag
 * with exactly one engine command on release, the size chip and the keyframe diamond. View coordinates are dp (the
 * shared geometry's points); sequence coordinates are frame pixels. iOS twin: the `VideosModel` extension in
 * VideoPreviewModel.swift.
 */
class VideoPreviewModel(internal val host: VideoPreviewHost, private val scope: CoroutineScope, private val now: () -> Long = { System.nanoTime() / 1_000_000 }) {
    companion object {
        /** Movement below this (dp) is a tap. */
        const val TAP_SLOP = 6.0
        /** A touch held this long (ms) without moving, then lifted, is a hold (the clip's menu), as the timeline's. */
        const val HOLD_MILLIS = 350L
        /** A second tap this soon (ms) and near (dp) toggles play / pause. */
        const val DOUBLE_TAP_MILLIS = 300L
        const val DOUBLE_TAP_DISTANCE = 44.0

        /** [quad] turned by [degrees] (clockwise, y down) about [pivot], in the item's [parent] space (so a squashed graphic
         *  canvas turns its layer as the engine will). */
        fun rotated(quad: List<Offset>, degrees: Double, pivot: Offset, parent: VideoAffine): List<Offset> {
            val inverse = parent.inverted() ?: return quad
            val c = inverse.apply(pivot)
            val r = degrees * PI / 180
            val cosR = cos(r)
            val sinR = sin(r)
            return quad.map { p ->
                val l = inverse.apply(p)
                val dx = (l.x - c.x).toDouble()
                val dy = (l.y - c.y).toDouble()
                parent.apply(Offset((c.x + cosR * dx - sinR * dy).toFloat(), (c.y + sinR * dx + cosR * dy).toFloat()))
            }
        }

        /**
         * The command a gesture's value commits. Layers: `graphics.set` (a non-uniform layer keeps its width-to-height
         * ratio: both scales take the same factor, and FilmCraft's width parameter is `scale_width`). Clips:
         * `effects.setParam` on Motion. The engine writes a keyframe at the playhead when the property is animated, a
         * static value otherwise.
         */
        fun transformCommand(item: VideoOverlayItem, kind: VideoTransformKind, value: VideoTransformValue): Pair<String, JSONObject>? {
            val json: Any = when {
                kind == VideoTransformKind.Position && value is VideoTransformValue.Point -> JSONArray().put(value.value.x.toDouble()).put(value.value.y.toDouble())
                kind != VideoTransformKind.Position && value is VideoTransformValue.Number -> value.value
                else -> return null
            }
            if (!item.isLayer) return "effects.setParam" to JSONObject().put("clip", item.clip).put("effect", "motion").put("param", kind.wire).put("value", json)
            var props = JSONObject().put(kind.wire, json)
            if (kind == VideoTransformKind.Scale && value is VideoTransformValue.Number && abs(item.scale - item.scaleWidth) > 1e-9 && item.scale > 0) {
                val k = value.value / item.scale
                props = JSONObject().put("scale", item.scale * k).put("scale_width", item.scaleWidth * k)
            }
            return "graphics.set" to JSONObject().put("clip", item.clip).put("layer", item.layer ?: 0).put("props", props)
        }

        /** The clip's media time at [playhead] (keyframes are stored in media ticks; frame holds are ignored). */
        fun mediaTime(clip: JSONObject, playhead: Long): Long {
            val speed = abs(if (clip.has("speed") && !clip.isNull("speed")) clip.optDouble("speed", 1.0) else 1.0)
            val scaled = ((playhead - clip.optLong("start")) * speed).roundToLong()
            if (clip.optBoolean("reverse")) return clip.optLong("sourceIn") + (clip.optLong("duration") * speed).roundToLong() - scaled - 1
            return clip.optLong("sourceIn") + scaled
        }

        private fun JSONObject.textOf(key: String): String? = opt(key)?.takeIf { it != JSONObject.NULL }?.toString()
    }

    /** The paused playhead's item boxes (top-most first). */
    var overlays by mutableStateOf(listOf<VideoOverlayItem>()); private set
    /** The frame size the overlays are in (sequence px). */
    var overlayFrame by mutableStateOf(Size.Zero); private set
    /** What the overlays were read for: observed, so the handles come back once a read lands at a new playhead. */
    private var overlayKey by mutableStateOf<VideoOverlayKey?>(null)
    private var overlayFetching: VideoOverlayKey? = null
    var target by mutableStateOf<VideoPreviewTarget?>(null)
    var drag by mutableStateOf<VideoPreviewDrag?>(null); private set
    var held by mutableStateOf<VideoPreviewHeld?>(null); private set
    /** The property the last gesture edited (the keyframe diamond's). */
    var property by mutableStateOf(VideoTransformKind.Position); private set
    private var touch: VideoPreviewTouch? = null
    private data class Tap(val millis: Long, val point: Offset, val target: VideoPreviewTarget?)
    private var lastTap: Tap? = null
    private var selectJob: Job? = null
    /** Masks and effect points on the preview (VideoPreviewShapes.kt): the gesture in progress, the one just committed
     *  (drawn until the next revision), the mask vertex whose tangents show, the effect form's point values (unsaved
     *  edits included). */
    var shape by mutableStateOf<VideoShapeDrag?>(null); internal set
    var shapeHeld by mutableStateOf<VideoShapeDrag?>(null); internal set
    var maskVertex by mutableStateOf<Int?>(null); internal set
    var pointValues by mutableStateOf(mapOf<String, Any?>())
    /** The open form's generation (VideoFormOwner): bumps when the open form changes, never when it only moves between its
     *  bottom panel and the inspector or hides behind another inspector tab. */
    internal var formGeneration = 0
    /** The form generation whose mask or points the preview shows (null: none shown). A show that names no owner takes the
     *  current generation, so the form open now owns it. */
    internal var shapeOwner: Int? = null
    /** Titles (VideoTitleEditing.kt): taps on a selected title type it, a tap or drag outside the field ends the typing. */
    internal var titles: VideoTitleModel? = null

    internal val snapshot get() = host.snapshot
    private val sequence get() = snapshot.optJSONObject("sequence") ?: JSONObject()
    internal val revision get() = snapshot.textOf("revision")
    /** The run of revisions the model's own commands produced ([noteOwnRevision]). */
    internal val ownRevisions = VideoOwnRevisions()
    /** One of the model's own commands took the project from [before] to [after] (VideosModel's execute; the tests' engine). */
    fun noteOwnRevision(before: String?, after: String?) = ownRevisions.note(before, after)
    /** A gesture's value computed at [revision] still stands: the project moved on since only by the model's own commands
     *  (its commits, its deferred `timeline.select`, a title's settle), never by another edit (N2, N3). The base is that
     *  own revision, never the snapshot's read once the queue drains. Null: nothing to check. */
    fun commitStands(revision: String?): Boolean = revision == null || ownRevisions.stands(revision, this.revision)
    private val playhead get() = sequence.optLong("playhead")

    /** The selected item as the overlays list it now (null while it is not on the picture). */
    val item: VideoOverlayItem? get() = target?.let { t -> overlays.firstOrNull { t.matches(it) } }

    /** Handles show: an item (or a mask's or point's clip) is selected on the picture and the player is paused. */
    /** Not while a scrub runs or its frame shows, nor until the overlays were read at the playhead (the box would sit where
     *  the item was at the old frame); they come back as soon as that read lands. */
    val toolActive: Boolean get() = target != null && !host.isPlaying && !host.sampling && !host.scrubbing && overlayKey?.time == playhead &&
        (item != null || clipItem != null)

    /** A gesture runs (the monitor keeps its moves from anything under it). */
    val dragging: Boolean get() = drag != null || shape != null

    // Overlays

    private data class Decoded(val frame: Size?, val items: List<VideoOverlayItem>)

    private fun decode(text: String): Decoded {
        val reply = JSONObject(text)
        val items = reply.getJSONArray("items").let { a -> (0 until a.length()).map { VideoOverlayItem.from(a.getJSONObject(it)) } }
        val frame = reply.optJSONArray("frame")?.takeIf { it.length() == 2 }?.let { Size(it.getDouble(0).toFloat(), it.getDouble(1).toFloat()) }
        return Decoded(frame, items)
    }

    /** The overlays at the paused playhead (host op `overlays`), cached by (revision, playhead). Never while playing. */
    suspend fun refreshOverlays() {
        if (host.isPlaying) return
        val revision = revision
        val time = playhead
        val key = VideoOverlayKey(revision, time)
        if (key == overlayKey || key == overlayFetching) return
        overlayFetching = key
        try {
            val reply = try { host.overlays(time) } catch (e: CancellationException) { throw e } catch (e: Exception) { null } ?: return
            // Decoded off the main thread: a big project lists many items.
            val decoded = withContext(Dispatchers.Default) { runCatching { decode(reply) }.getOrNull() } ?: return
            // A newer state arrived meanwhile (or playback started): its own refresh follows.
            if (host.isPlaying || this.revision != revision || playhead != time) return
            val settings = sequence.optJSONObject("settings")
            overlayFrame = decoded.frame ?: Size(settings?.optDouble("width", 0.0)?.toFloat() ?: 0f, settings?.optDouble("height", 0.0)?.toFloat() ?: 0f)
            overlays = decoded.items
            overlayKey = key
            titles?.overlaysChanged(decoded.items)
            if (held?.revision != revision) held = null
            syncTargetToSelection()
        } finally {
            if (overlayFetching == key) overlayFetching = null
        }
    }

    /** The timeline selection the preview last followed ([syncTargetToSelection]); null until a project's first read. */
    private var seenSelection: List<Long>? = null

    /**
     * Spec §4.3: a clip selected on the timeline shows its handles. When the timeline's selection changes to one clip, the
     * preview selects it too (its first title layer for a title clip), so the handles, the diamond and the context bar act
     * on the same clip; when it is cleared, so is the preview's. Only a change counts: a tap on empty picture still clears
     * the preview's target while the timeline keeps its clip, and the selection a project opens with is the starting point.
     * A mask or point target, or a title being typed, is left alone. iOS twin: `syncPreviewTargetToSelection`.
     */
    /** A clip tile tapped (or activated with TalkBack): an explicit pick, so the next sync follows it even when it already
     *  was the selection (the one a project opens with, or one whose handles a tap on empty picture put away). A seen
     *  selection that matches nothing forces it; the opening baseline (null) is never used for this. */
    fun forceNextSync() { seenSelection = emptyList() }

    internal fun syncTargetToSelection() {
        val current = selection
        if (current == seenSelection) return
        val first = seenSelection == null
        seenSelection = current
        if (first || target?.isShape == true || titles?.editing != null) return
        if (current.size == 1) {
            val id = current[0]
            if (target?.clip == id) return
            target = VideoTitleModel.firstTitle(snapshotClip(id))?.preview ?: VideoPreviewTarget.Clip(id)
            property = VideoTransformKind.Position
        } else if (current.isEmpty() && target != null) {
            target = null
        }
    }

    /** After every refresh: a revision change cancels a gesture in progress (no commit), then the overlays follow. */
    suspend fun snapshotChanged() {
        cancelGestureIfStale()
        refreshOverlays()
    }

    /** `update()`'s hook: the same check, with the overlay read started after it, so it never holds the edit's `busy`. */
    fun snapshotChangedLater() {
        cancelGestureIfStale()
        scope.launch { refreshOverlays() }
    }

    private fun cancelGestureIfStale() {
        titles?.snapshotChanged()
        // The model's own commit or select landing does not count (N3): only another edit cancels a live gesture.
        drag?.let { if (!commitStands(it.revision)) cancelGesture() }
        shape?.let { if (!commitStands(it.revision)) cancelGesture() }
        shapeHeld?.let { if (it.revision != revision) shapeHeld = null }
    }

    /** Drops the gesture in progress without committing; the rest of the touch does nothing. */
    fun cancelGesture() {
        drag = null
        shape = null
        touch = touch?.copy(cancelled = true)
    }

    /** Starts or stops playback; a gesture in progress is dropped first. */
    fun togglePlay() {
        cancelGesture()
        host.togglePlay()
    }

    fun reset() {
        // Every open, create and close starts the engine's revisions at 1 again: an earlier project's run means nothing.
        ownRevisions.clear(); commitsPending = 0
        cancelGesture(); touch = null; selectJob?.cancel(); selectJob = null
        overlays = emptyList(); overlayKey = null; target = null; held = null; seenSelection = null; property = VideoTransformKind.Position; lastTap = null
        shapeHeld = null; maskVertex = null; pointValues = emptyMap(); shapeOwner = null
        titles?.reset()
    }

    // Mapping (view: dp)

    fun picture(view: Size): Rect = VideoPreviewGeometry.pictureRect(view, overlayFrame)
    fun viewQuad(quad: List<Offset>, view: Size): List<Offset> = quad.map { VideoPreviewGeometry.toView(it, view, overlayFrame) }
    fun viewPoint(p: Offset, view: Size): Offset = VideoPreviewGeometry.toView(p, view, overlayFrame)

    /** The outline to draw for the selected item: the live drag, else a just-committed one, else the overlays'. */
    val quad: List<Offset>? get() {
        drag?.let { return it.quad }
        val item = item ?: return null
        held?.let { if (it.target == target) return it.quad }
        return item.quad
    }

    /** Selects [target] on the preview for a new gesture (the keyframe diamond keys position again), as a tap does. */
    fun select(target: VideoPreviewTarget) {
        this.target = target
        property = VideoTransformKind.Position
    }

    internal val overlaysFresh: Boolean get() = overlayKey == VideoOverlayKey(revision, playhead)

    // Touches

    fun touchBegan(point: Offset, view: Size) {
        touch = VideoPreviewTouch(point, at = now())
        drag = null; shape = null
        // Not while a commit is on its way (M1): its outline holds, so no drag can start from the overlays it is about to
        // replace (a second drag of the same item would write over the first one's value).
        if (held != null && !host.busy && commitsPending == 0) held = null
        if (shapeHeld != null && !host.busy && commitsPending == 0) shapeHeld = null
    }

    fun touchMoved(point: Offset, view: Size) {
        var touch = touch ?: return
        if (touch.cancelled) return
        if (drag == null && shape == null) {
            if (touch.moved || hypot((point.x - touch.start.x).toDouble(), (point.y - touch.start.y).toDouble()) < TAP_SLOP) return
            touch = touch.copy(moved = true); this.touch = touch
            // A drag outside the title being typed ends the typing; the rest of this touch does nothing.
            if (titles?.typingInline == true) { titles?.end(); this.touch = touch.copy(cancelled = true); return }
            if (host.isPlaying || host.sampling || held != null || shapeHeld != null || !overlaysFresh) return
            // A mask or point target edits only that (layers and clips are not hit while it shows).
            if (target?.isShape == true) {
                shape = beginShapeDrag(touch.start, view) ?: return
            } else {
                val begun = beginDrag(touch.start, view) ?: return
                selectJob?.cancel(); selectJob = null
                drag = begun
            }
        }
        if (shape != null) updateShapeDrag(point) else updateDrag(point, view)
    }

    fun touchEnded(point: Offset, view: Size) {
        val touch = touch ?: return
        this.touch = null
        if (touch.cancelled) { drag = null; shape = null; return }
        if (shape != null) { finishShapeDrag(); return }
        if (drag != null) { finishDrag(); return }
        if (!touch.moved && now() - touch.at >= HOLD_MILLIS && hold(touch.start, view)) return
        if (!touch.moved) tap(touch.start, view)
    }

    /** Held and lifted in place (a hold that moves is a drag): on the selected layer or clip, paused, its clip's menu
     *  opens and anything waiting on the last tap (a selection, typing) is dropped. False elsewhere (it is a tap then). */
    /** Where the hold that opened the clip's menu was (view dp): the menu opens there. */
    var holdPoint by mutableStateOf<Offset?>(null); private set

    private fun hold(point: Offset, view: Size): Boolean {
        if (!toolActive || target?.isShape == true) return false
        val selected = item ?: return false
        val outline = quad ?: return false
        if (VideoPreviewGeometry.hit(point, listOf(viewQuad(outline, view)), picture = picture(view)) != 0) return false
        holdPoint = point
        if (!host.openClipMenu(selected.clip)) return false
        cancelGesture(); touch = null
        selectJob?.cancel(); selectJob = null
        titles?.cancelPendingEdit()
        lastTap = null
        return true
    }

    /** The system took the touch (no release): drop the gesture without committing. */
    fun touchCancelled() {
        if (touch == null) return
        cancelGesture(); touch = null
    }

    /** A single tap selects at once (the timeline selection follows a moment later); a second tap within 0.3 s toggles
     *  play / pause and puts the first tap's selection back. A tap on a title that is already selected starts typing it
     *  once the double-tap window passes with no second tap (so the first tap of a double tap never opens the field).
     *  While a title is typed on the preview, a tap outside its field ends the typing and does nothing else. */
    fun tap(point: Offset, view: Size) {
        if (titles?.tapWhileTyping() == true) { lastTap = null; return }
        titles?.cancelPendingEdit()
        val millis = now()
        val last = lastTap
        if (last != null && millis - last.millis <= DOUBLE_TAP_MILLIS &&
            hypot((point.x - last.point.x).toDouble(), (point.y - last.point.y).toDouble()) <= DOUBLE_TAP_DISTANCE) {
            lastTap = null
            selectJob?.cancel(); selectJob = null
            if (!host.isPlaying) target = last.target
            togglePlay()
            return
        }
        lastTap = Tap(millis, point, target)
        if (host.isPlaying || host.sampling) return
        if (target?.isShape == true) { shapeTap(point, view); return }
        // The overlays are still the last frame's (a frame step, an edit): selecting from them could pick an item that is no
        // longer there. The tap only counts toward a double tap.
        if (!overlaysFresh) return
        val items = overlays.filter { !it.adjustment }
        val index = VideoPreviewGeometry.hit(point, items.map { viewQuad(it.quad, view) }, picture = picture(view))
        if (index == null) { target = null; return }
        val item = items[index]
        val reselected = target == item.target
        target = item.target
        property = VideoTransformKind.Position
        if (VideoTitleModel.isTitle(item)) titles?.titleTapped(VideoTitleTarget(item.clip, item.layer ?: 0), reselected, item.text.orEmpty())
        if (item.clip in selection) return
        selectJob?.cancel()
        val steps = listOf("timeline.select" to JSONObject().put("clips", JSONArray().put(item.clip)))
        selectJob = scope.launch {
            delay(DOUBLE_TAP_MILLIS)
            selectJob = null
            host.runSteps(steps)
        }
    }

    private val selection: List<Long> get() = sequence.optJSONArray("selection")?.let { a -> (0 until a.length()).map { a.optLong(it) } }.orEmpty()

    /** The drag a touch at [start] grabs: the selected item's corner (scale), knob (rotate) or inside (move), else the item
     *  under it (selected and moved). Locked layers and adjustment clips are never transformed. */
    private fun beginDrag(start: Offset, view: Size): VideoPreviewDrag? {
        var grabbed: Pair<VideoOverlayItem, VideoTransformKind>? = null
        val selected = item
        if (selected != null && !selected.locked) {
            val quad = viewQuad(selected.quad, view)
            val handle = VideoPreviewGeometry.handle(start, quad)
            if (handle != null && (handle == VideoHandle.Rotate || scalable(selected))) {
                grabbed = selected to if (handle == VideoHandle.Rotate) VideoTransformKind.Rotation else VideoTransformKind.Scale
            } else if (VideoPreviewGeometry.hit(start, listOf(quad), picture = picture(view)) == 0) {
                grabbed = selected to VideoTransformKind.Position
            }
        }
        if (grabbed == null) {
            val items = overlays.filter { !it.adjustment }
            val index = VideoPreviewGeometry.hit(start, items.map { viewQuad(it.quad, view) }, picture = picture(view)) ?: return null
            if (items[index].locked) return null
            grabbed = items[index] to VideoTransformKind.Position
            target = items[index].target
        }
        val (item, kind) = grabbed
        val value: VideoTransformValue = when (kind) {
            VideoTransformKind.Position -> VideoTransformValue.Point(item.position)
            VideoTransformKind.Scale -> VideoTransformValue.Number(item.scale)
            VideoTransformKind.Rotation -> VideoTransformValue.Number(item.rotation)
        }
        return VideoPreviewDrag(item, kind, revision, start, start, quad = item.quad, value = value)
    }

    private fun updateDrag(point: Offset, view: Size) {
        var drag = drag ?: return
        val item = drag.item
        val picture = picture(view)
        val fit = if (overlayFrame.width > 0) picture.width.toDouble() / overlayFrame.width else 0.0
        if (fit <= 0) return
        val pivot = viewPoint(item.pivot, view)
        drag = when (drag.kind) {
            VideoTransformKind.Position -> {
                val raw = Offset(point.x - drag.start.x, point.y - drag.start.y)
                val snap = VideoPreviewGeometry.snapMove(viewQuad(item.quad, view), raw, picture)
                val position = VideoPreviewGeometry.moveValue(item.position, snap.delta, item.parent, view, overlayFrame)
                drag.copy(value = VideoTransformValue.Point(position), guides = snap.guides,
                    quad = item.quad.map { Offset((it.x + snap.delta.x / fit).toFloat(), (it.y + snap.delta.y / fit).toFloat()) })
            }
            VideoTransformKind.Scale -> {
                val scale = VideoPreviewGeometry.scale(drag.start, point, pivot, item.scale)
                val k = if (item.scale > 0) scale / item.scale else 1.0
                drag.copy(value = VideoTransformValue.Number(scale),
                    quad = item.quad.map { Offset((item.pivot.x + (it.x - item.pivot.x) * k).toFloat(), (item.pivot.y + (it.y - item.pivot.y) * k).toFloat()) })
            }
            VideoTransformKind.Rotation -> {
                val total = drag.rotationTotal + VideoPreviewGeometry.rotationStep(drag.last, point, pivot)
                val angle = VideoPreviewGeometry.snapRightAngle(item.rotation + total)
                drag.copy(rotationTotal = total, value = VideoTransformValue.Number(angle), quad = rotated(item.quad, angle - item.rotation, item.pivot, item.parent))
            }
        }
        this.drag = drag.copy(last = point)
    }

    private fun finishDrag() {
        val drag = drag ?: return
        this.drag = null
        // The project changed under the gesture, or playback started: nothing is written.
        if (!commitStands(drag.revision) || host.isPlaying) return
        val value = drag.value
        val unchanged = when {
            drag.kind == VideoTransformKind.Position && value is VideoTransformValue.Point ->
                abs(value.value.x - drag.item.position.x) < 1e-6 && abs(value.value.y - drag.item.position.y) < 1e-6
            drag.kind == VideoTransformKind.Scale && value is VideoTransformValue.Number -> abs(value.value - drag.item.scale) < 1e-6
            drag.kind == VideoTransformKind.Rotation && value is VideoTransformValue.Number -> abs(value.value - drag.item.rotation) < 1e-6
            else -> true
        }
        if (unchanged) return
        held = VideoPreviewHeld(drag.item.target, drag.quad, drag.revision)
        commitTransform(drag.item, drag.kind, value, drag.revision)
    }

    /** One engine command for one gesture (one undo step); the clip is selected after it when it was not yet. */
    /** Not written (dropped, refused or failed): the moved outline is put back. */
    fun commitTransform(item: VideoOverlayItem, kind: VideoTransformKind, value: VideoTransformValue, revision: String? = null) {
        val command = transformCommand(item, kind, value) ?: return
        property = kind
        val steps = mutableListOf(command)
        if (item.clip !in selection) steps += "timeline.select" to JSONObject().put("clips", JSONArray().put(item.clip))
        val committed = held
        commit(steps, revision) { landed -> if (!landed && held == committed) held = null }
    }

    /** Preview gesture commits sent and not yet answered. */
    private var commitsPending = 0
    /** A gesture's commit ([VideoPreviewHost.runCommit]): pending until [done] runs (the outline it left holds meanwhile). */
    internal fun commit(steps: List<Pair<String, JSONObject>>, revision: String?, done: (landed: Boolean) -> Unit) {
        commitsPending++
        host.runCommit(steps, revision) { landed -> commitsPending = maxOf(0, commitsPending - 1); done(landed) }
    }

    /** Corners scale the item: always for a layer (both scales take one factor); for a clip only while its Motion has
     *  Uniform Scale on, since one `scale` command cannot keep a separate width. */
    fun scalable(item: VideoOverlayItem): Boolean {
        if (item.isLayer) return true
        if (abs(item.scale - item.scaleWidth) >= 1e-9) return false
        val motion = snapshotClip(item.clip)?.optJSONArray("effects")?.objects()?.firstOrNull { it.optString("effect") == "motion" }
        val uniform = motion?.optJSONObject("params")?.optJSONObject("uniform_scale")?.opt("value")
        return uniform != false
    }

    // Chip and keyframe diamond

    /** `W × H px` (the outline's bounding size in sequence px), the scale while scaling, the angle while rotating. */
    val chip: VideoPreviewChip? get() {
        val quad = quad?.takeIf { it.isNotEmpty() } ?: return null
        val drag = drag
        val value = drag?.value
        if (drag != null && value is VideoTransformValue.Number) when (drag.kind) {
            VideoTransformKind.Scale -> return VideoPreviewChip.Percent(value.value)
            VideoTransformKind.Rotation -> return VideoPreviewChip.Degrees(value.value)
            VideoTransformKind.Position -> {}
        }
        val w = (quad.maxOf { it.x.toDouble() } - quad.minOf { it.x.toDouble() })
        val h = (quad.maxOf { it.y.toDouble() } - quad.minOf { it.y.toDouble() })
        return VideoPreviewChip.Dimensions(Math.round(w).toInt(), Math.round(h).toInt())
    }

    /** The property the diamond toggles: the one the current (or last) gesture edits, position by default. */
    val keyframeProperty: VideoTransformKind get() = drag?.kind ?: property

    internal fun snapshotClip(clip: Long): JSONObject? =
        sequence.optJSONArray("video").objects().flatMap { it.optJSONArray("items").objects() }.firstOrNull { it.optLong("clip") == clip }

    private fun keyframeEffect(item: VideoOverlayItem, clip: JSONObject): Int? =
        item.effectIndex ?: clip.optJSONArray("effects").objects().indexOfFirst { it.optString("effect") == "motion" }.takeIf { it >= 0 }

    /** The diamond is filled: the property has a keyframe at the playhead. */
    val hasKeyframe: Boolean get() {
        val item = item ?: return false
        val clip = snapshotClip(item.clip) ?: return false
        val effects = clip.optJSONArray("effects").objects()
        val effect = keyframeEffect(item, clip)?.takeIf { it in effects.indices } ?: return false
        val points = effects[effect].optJSONObject("params")?.optJSONObject(keyframeProperty.wire)?.optJSONArray("points").objects()
        val time = mediaTime(clip, playhead)
        val tolerance = maxOf(1L, host.ticksPerFrame / 2)
        return points.any { abs(it.optLong("time") - time) < tolerance }
    }

    /** Adds (or removes) a keyframe at the playhead for the property the last gesture edited. */
    fun toggleKeyframe() {
        val item = item?.takeIf { !it.locked } ?: return
        val effect: Any = item.effectIndex ?: "motion"
        val params = mutableListOf(keyframeProperty.wire)
        // A layer scaled apart in width keys its width too, so the pair keeps animating together (two commands: a tap,
        // not a gesture).
        if (keyframeProperty == VideoTransformKind.Scale && item.isLayer && abs(item.scale - item.scaleWidth) > 1e-9) params += "scale_width"
        host.runSteps(params.map { "effects.addKeyframe" to JSONObject().put("clip", item.clip).put("effect", effect).put("param", it) })
    }
}
