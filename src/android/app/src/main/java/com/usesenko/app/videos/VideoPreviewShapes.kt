package com.usesenko.app.videos

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.abs

/**
 * A mask or effect-point gesture in progress, in the clip's source pixels: only the drawing moves; release commits one
 * command (`masks.moveVertex`, `masks.translate` or `effects.setParam`). iOS twin: VideoShapeDrag (VideoPreviewShapes.swift).
 */
data class VideoShapeDrag(
    val target: VideoPreviewTarget,
    val grab: Grab,
    /** The revision the gesture began at: any other revision on release cancels it. */
    val revision: String?,
    /** The touch's start (view dp). */
    val start: Offset,
    /** View dp → source pixels (the inverse of the clip matrix and the picture fit). */
    val fromView: VideoAffine,
    /** Where the grabbed point started (source px): the vertex, the tangent's end, the parameter's value; zero for [Grab.Path]. */
    val origin: Offset,
    val delta: Offset = Offset.Zero,
) {
    sealed interface Grab {
        /** A mask vertex ([VideoMaskHandle.Point]) or one of its tangent handles. */
        data class Vertex(val index: Int, val handle: VideoMaskHandle) : Grab
        /** The whole mask (a drag inside its closed path). */
        data object Path : Grab
        /** An effect point parameter. */
        data class Point(val param: String) : Grab
    }

    val value: Offset get() = origin + delta
}

/** The target mask's path (source px). */
data class VideoMaskShape(val vertices: List<VideoMaskVertex>, val closed: Boolean)

/** The pure rules of masks and effect points on the preview (unit-tested). */
object VideoPreviewShapes {
    /** The vertices after [drag], as the engine will write them: a tangent drag keeps the opposite tangent mirrored
     *  (`masks.moveVertex` without `breakHandles`). */
    fun applying(drag: VideoShapeDrag, vertices: List<VideoMaskVertex>): List<VideoMaskVertex> = when (val grab = drag.grab) {
        is VideoShapeDrag.Grab.Vertex -> vertices.mapIndexed { i, v ->
            if (i != grab.index) v else {
                val to = drag.value
                when (grab.handle) {
                    VideoMaskHandle.Point -> v.copy(p = to)
                    VideoMaskHandle.In -> v.copy(tIn = to - v.p, tOut = v.p - to)
                    VideoMaskHandle.Out -> v.copy(tOut = to - v.p, tIn = v.p - to)
                }
            }
        }
        VideoShapeDrag.Grab.Path -> vertices.map { it.copy(p = it.p + drag.delta) }
        is VideoShapeDrag.Grab.Point -> vertices
    }

    /** A parameter that gets a crosshair: a point, except Motion's Position (the clip box's) and offsets. */
    fun isPreviewPoint(info: JSONObject, effect: String): Boolean {
        if (info.optString("type") != "point" || (effect == "motion" && info.optString("id") == "position")) return false
        return !isOffsetPoint(info)
    }

    /** A point parameter that is an offset (Move's Offset From, Turbulence): FilmCraft gives positions an automatic (NaN,
     *  here null) default coordinate, offsets a concrete one. */
    fun isOffsetPoint(info: JSONObject): Boolean {
        val fallback = info.optJSONArray("default") ?: return false
        return fallback.length() == 2 && (0 until 2).none { fallback.isNull(it) }
    }

    /** Source px for the engine, without Float noise (659.99994 → 660). */
    private fun pair(p: Offset): JSONArray = JSONArray().put(Math.round(p.x * 1000.0) / 1000.0).put(Math.round(p.y * 1000.0) / 1000.0)

    /** The one command a mask or point gesture commits (source px). */
    fun command(drag: VideoShapeDrag): Pair<String, JSONObject>? {
        val target = drag.target
        val grab = drag.grab
        return when {
            target is VideoPreviewTarget.Mask && grab is VideoShapeDrag.Grab.Vertex -> "masks.moveVertex" to JSONObject().put("clip", target.clip)
                .put("effect", target.effect).put("mask", target.mask).put("vertex", grab.index).put("handle", grab.handle.wire).put("to", pair(drag.value))
            target is VideoPreviewTarget.Mask && grab == VideoShapeDrag.Grab.Path -> "masks.translate" to JSONObject().put("clip", target.clip)
                .put("effect", target.effect).put("mask", target.mask).put("delta", pair(drag.delta))
            target is VideoPreviewTarget.Point && grab is VideoShapeDrag.Grab.Point -> "effects.setParam" to JSONObject().put("clip", target.clip)
                .put("effect", target.effect).put("param", grab.param).put("value", pair(drag.value))
            else -> null
        }
    }
}

// Masks and effect points on the preview (V3). iOS twin: the VideosModel extension in VideoPreviewShapes.swift.

/** The clip a mask or point target belongs to, as the overlays list it now (null while it is not on the picture). */
val VideoPreviewModel.clipItem: VideoOverlayItem?
    get() {
        val target = target?.takeIf { it.isShape } ?: return null
        return overlays.firstOrNull { !it.isLayer && it.clip == target.clip }
    }

/** Source pixels → view dp for the target's clip (its matrix, then the picture fit). */
fun VideoPreviewModel.sourceToView(view: Size): VideoAffine? = clipItem?.let { VideoMaskGeometry.sourceToView(it.matrix, view, overlayFrame) }

/** Mask controls shows its mask on the preview: the path and its vertices (no vertex selected for a new mask). [owner]: the
 *  form generation of the form asking (captured when it appeared): a form that has since closed shows nothing. */
fun VideoPreviewModel.showMask(clip: Long, effect: Int, mask: Int, owner: Int = formGeneration) {
    if (owner != formGeneration) return
    shapeOwner = owner
    val next = VideoPreviewTarget.Mask(clip, effect, mask)
    if (target == next) return
    cancelGesture(); maskVertex = null; shapeHeld = null
    target = next
}

/** Effect controls shows the effect's point parameters as crosshairs; an effect with none shows nothing. [owner]: as
 *  [showMask]'s. */
fun VideoPreviewModel.showPoints(clip: Long, effect: Int, owner: Int = formGeneration) {
    if (owner != formGeneration) return
    shapeOwner = owner
    val params = pointParams(clip, effect)
    val first = params.firstOrNull() ?: run { endShape(owner); return }
    val current = target
    if (current is VideoPreviewTarget.Point && current.clip == clip && current.effect == effect && current.param in params) return
    cancelGesture(); shapeHeld = null
    target = VideoPreviewTarget.Point(clip, effect, first)
}

/** The form of generation [owner] closed (or no longer shows a shape): its mask or points go. A shape another form showed
 *  since stays. */
fun VideoPreviewModel.endShape(owner: Int) {
    if (shapeOwner != owner) return
    endShape()
}

/** The form that showed a mask or points closed: the preview puts them away. */
fun VideoPreviewModel.endShape() {
    shapeOwner = null
    pointValues = emptyMap()
    if (target?.isShape != true) return
    cancelGesture(); target = null; maskVertex = null; shapeHeld = null
}

/** The gesture whose drawing shows: the one in progress, else the commit in flight (until the next revision). */
private val VideoPreviewModel.shapeShown: VideoShapeDrag?
    get() = shape ?: shapeHeld?.takeIf { it.revision == revision }

/** The target mask (source px): `snapshot.masks` at the playhead, with the gesture applied. */
val VideoPreviewModel.mask: VideoMaskShape?
    get() {
        val target = target as? VideoPreviewTarget.Mask ?: return null
        val entry = snapshot.optJSONObject("masks")?.optJSONArray("masks").objects()
            .firstOrNull { it.optLong("clip") == target.clip && it.optInt("effect") == target.effect && it.optInt("mask") == target.mask } ?: return null
        val path = entry.optJSONObject("path") ?: JSONObject()
        var vertices = path.optJSONArray("vertices").objects().map(VideoMaskVertex::from)
        shapeShown?.let { if (it.target == target) vertices = VideoPreviewShapes.applying(it, vertices) }
        return VideoMaskShape(vertices, !path.has("closed") || path.isNull("closed") || path.optBoolean("closed"))
    }

/** The effect's point parameters that get a crosshair ([VideoPreviewShapes.isPreviewPoint]). */
fun VideoPreviewModel.pointParams(clip: Long, effect: Int): List<String> {
    val id = snapshotClip(clip)?.optJSONArray("effects").objects().getOrNull(effect)?.optString("effect") ?: return emptyList()
    val definition = snapshot.optJSONArray("effects").objects().firstOrNull { it.optString("id") == id } ?: return emptyList()
    return definition.optJSONArray("paramInfo").objects().filter { VideoPreviewShapes.isPreviewPoint(it, id) }.map { it.optString("id") }
}

/** A point parameter's value (source px): the gesture's, else the effect form's unsaved edit, else the snapshot's; an
 *  automatic (null) coordinate is the source centre. */
fun VideoPreviewModel.pointValue(param: String): Offset? {
    val target = target as? VideoPreviewTarget.Point ?: return null
    val item = clipItem ?: return null
    shapeShown?.let { if (it.target.clip == target.clip && it.grab == VideoShapeDrag.Grab.Point(param)) return it.value }
    val stored = if (param in pointValues) pointValues[param]
        else snapshotClip(target.clip)?.optJSONArray("effects").objects().getOrNull(target.effect)?.optJSONObject("params")?.optJSONObject(param)?.opt("value")
    val source = item.sourceSize?.takeIf { it.size == 2 } ?: listOf(overlayFrame.width.toDouble(), overlayFrame.height.toDouble())
    val a = stored as? JSONArray
    fun axis(i: Int): Double = (a?.opt(i) as? Number)?.toDouble() ?: (source[i] / 2)
    return Offset(axis(0).toFloat(), axis(1).toFloat())
}

/** What a drag that starts at [start] grabs: the selected vertex's tangent, a vertex, the inside of the mask; or the
 *  nearest crosshair (which becomes the point target's parameter). */
internal fun VideoPreviewModel.beginShapeDrag(start: Offset, view: Size): VideoShapeDrag? {
    val target = target ?: return null
    val toView = sourceToView(view) ?: return null
    val fromView = toView.inverted() ?: return null
    fun drag(target: VideoPreviewTarget, grab: VideoShapeDrag.Grab, origin: Offset) = VideoShapeDrag(target, grab, revision, start, fromView, origin)
    return when (target) {
        is VideoPreviewTarget.Mask -> {
            val mask = mask ?: return null
            when (val hit = VideoMaskGeometry.hit(start, mask.vertices.map { it.mapped(toView) }, mask.closed, maskVertex) ?: return null) {
                is VideoMaskHit.Vertex -> {
                    maskVertex = hit.index
                    drag(target, VideoShapeDrag.Grab.Vertex(hit.index, VideoMaskHandle.Point), mask.vertices[hit.index].p)
                }
                is VideoMaskHit.Tangent -> {
                    val v = mask.vertices[hit.index]
                    drag(target, VideoShapeDrag.Grab.Vertex(hit.index, hit.handle), v.p + if (hit.handle == VideoMaskHandle.In) v.tIn else v.tOut)
                }
                VideoMaskHit.Inside -> drag(target, VideoShapeDrag.Grab.Path, Offset.Zero)
            }
        }
        is VideoPreviewTarget.Point -> {
            val params = pointParams(target.clip, target.effect)
            val values = params.mapNotNull { pointValue(it) }
            if (values.size != params.size) return null
            val index = VideoMaskGeometry.nearest(start, values.map(toView::apply)) ?: return null
            val focused = VideoPreviewTarget.Point(target.clip, target.effect, params[index])
            this.target = focused
            drag(focused, VideoShapeDrag.Grab.Point(params[index]), values[index])
        }
        is VideoPreviewTarget.Layer, is VideoPreviewTarget.Clip -> null
    }
}

internal fun VideoPreviewModel.updateShapeDrag(point: Offset) {
    val drag = shape ?: return
    shape = drag.copy(delta = drag.fromView.applyVector(point - drag.start))
}

internal fun VideoPreviewModel.finishShapeDrag() {
    val drag = shape ?: return
    shape = null
    // The project changed under the gesture, or playback started: nothing is written.
    if (!commitStands(drag.revision) || host.isPlaying) return
    if (abs(drag.delta.x) <= 1e-6 && abs(drag.delta.y) <= 1e-6) return
    val command = VideoPreviewShapes.command(drag) ?: return
    shapeHeld = drag
    // Not written (dropped, refused or failed): the moved shape is put back.
    commit(listOf(command), drag.revision) { landed -> if (!landed && shapeHeld == drag) shapeHeld = null }
}

/** A tap with a mask showing selects the vertex under it (its tangents show) or, elsewhere, none; a tap on a crosshair
 *  focuses its parameter. Layers and clips are not hit. */
internal fun VideoPreviewModel.shapeTap(point: Offset, view: Size) {
    val toView = sourceToView(view) ?: return
    when (val target = target) {
        is VideoPreviewTarget.Mask -> {
            val mask = mask ?: return
            when (val hit = VideoMaskGeometry.hit(point, mask.vertices.map { it.mapped(toView) }, mask.closed, maskVertex)) {
                is VideoMaskHit.Vertex -> maskVertex = hit.index
                is VideoMaskHit.Tangent -> {}
                VideoMaskHit.Inside, null -> maskVertex = null
            }
        }
        is VideoPreviewTarget.Point -> {
            val params = pointParams(target.clip, target.effect)
            val values = params.mapNotNull { pointValue(it) }
            if (values.size == params.size) VideoMaskGeometry.nearest(point, values.map(toView::apply))?.let {
                this.target = VideoPreviewTarget.Point(target.clip, target.effect, params[it])
            }
        }
        else -> {}
    }
}
