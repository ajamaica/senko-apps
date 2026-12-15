package com.usesenko.app.images.ui

import android.provider.Settings
import androidx.compose.foundation.Canvas
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.ClipOp
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.PathFillType
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.images.ImagesCanvasGeometry
import com.usesenko.app.images.ImagesGuide
import com.usesenko.app.images.ImagesHandle
import com.usesenko.app.images.ImagesModel
import com.usesenko.app.images.ImagesPoint
import com.usesenko.app.images.ImagesRect
import com.usesenko.app.images.ImagesState
import com.usesenko.app.images.ImagesTools
import com.usesenko.app.images.VectorPoint
import kotlinx.coroutines.delay
import org.json.JSONObject
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.sin
import kotlin.math.max
import kotlin.math.min

/**
 * What the canvas draws over the image while you work, before the engine answers: the in-flight brush stroke (brush
 * colour × opacity at the brush's on-screen width; Erase draws a 50% paper stroke), clipped to the selection (even-odd,
 * as the engine clips the committed one), the marquee being dragged (rectangle or ellipse), and the selection's marching
 * ants (black dashes over a white line, moving at 15 fps; still with animations off or while a gesture is in flight)
 * traced from `selectionOutline`, else the `selectionBounds` rectangle. [points] (the stroke in flight) and [held] (finished
 * strokes waiting for the engine, each drawn until its own answer arrives) are document pixels; [frame] maps them
 * for this canvas size. Move's box is drawn on top by [ImagesMoveBox] (the shared EditorTransformBox). Draws only: it has no pointer input, so touches reach the canvas under it. iOS twin:
 * ImagesCanvasOverlay.swift.
 */
@Composable
internal fun ImagesCanvasOverlay(
    state: ImagesState, model: ImagesModel, points: List<VectorPoint>, held: Collection<List<VectorPoint>>, inFlight: Boolean,
    frame: (Size) -> ImagesCanvasFrame?, crop: ImagesCropOverlay? = null, modifier: Modifier = Modifier,
) {
    val sampling = model.sampling != null
    val marquee by remember(state.inspector, sampling) {
        derivedStateOf { state.inspector == ImagesTools.Inspector.SELECTION && (!sampling && points.size > 1 || held.any { it.size > 1 }) }
    }
    val selected = state.document?.optBoolean("hasSelection") == true
    val ants = selected || marquee
    val context = LocalContext.current
    val still = remember { runCatching { Settings.Global.getFloat(context.contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f) == 0f }.getOrDefault(false) }
    val phase = remember { mutableFloatStateOf(0f) }
    LaunchedEffect(ants, still, inFlight) {
        if (!ants || still || inFlight) return@LaunchedEffect
        while (true) { delay(1000L / 15); phase.floatValue = (phase.floatValue + 24f / 15f) % 8f }
    }
    val cache = remember { SelectionCache() }
    val paper = MaterialTheme.colorScheme.surface
    val ember = MaterialTheme.colorScheme.primary
    val label = stringResource(R.string.images_selection)
    Canvas(modifier.then(if (ants) Modifier.semantics { contentDescription = label }.testTag("images.canvas.ants") else Modifier)) {
        val f = frame(size) ?: return@Canvas
        val selection = cache.path(state.document, f)
        val inks = held.filter { it.isNotEmpty() } + if (!sampling && points.isNotEmpty()) listOf(points.toList()) else emptyList()
        if (state.inspector == ImagesTools.Inspector.PAINT && inks.isNotEmpty()) {
            val stroke = { inks.forEach { drawLiveStroke(it, f, model, paper) } }
            if (selection != null) clipPath(selection, ClipOp.Intersect) { stroke() } else stroke()
        }
        val unit = 1.dp.toPx()
        val marquees = if (state.inspector == ImagesTools.Inspector.SELECTION) inks.filter { it.size > 1 }.map { marqueePath(it.first(), it.last(), f, model.selectEllipse) } else emptyList()
        for (path in listOfNotNull(selection) + marquees) {
            // style: exception (Document and canvas content: the marching ants' white under-stroke, drawn over the image)
            drawPath(path, Color.White, style = Stroke(unit))
            // style: exception (Document and canvas content: the marching ants' black dashes, drawn over the image)
            drawPath(path, Color.Black, style = Stroke(unit, pathEffect = PathEffect.dashPathEffect(floatArrayOf(4 * unit, 4 * unit), phase.floatValue * unit)))
        }
        if (crop != null) drawCropFrame(crop, f, ember, paper, document = state.snapshot?.bitmap?.let { Size(it.width.toFloat(), it.height.toFloat()) })
    }
}

/** Move's box as the canvas draws it: document pixels, degrees clockwise about its centre, and the snap guides it met. */
internal data class ImagesMoveFrame(val rect: ImagesRect, val angle: Double, val guides: List<ImagesGuide> = emptyList())

/** Crop's frame as the canvas draws it: document pixels, degrees clockwise about its centre, and whether a drag holds it. */
internal data class ImagesCropOverlay(val rect: ImagesRect, val angle: Double, val dragging: Boolean)

/**
 * The crop frame: the image outside it dimmed 50% (even-odd), a 2-dp ember outline, rule-of-thirds lines while a drag holds
 * it (interpolated from the rotated corners), and the 8 handles (no rotate knob: Straighten is the slider). iOS twin:
 * ImagesCanvasOverlay.cropFrame.
 */
private fun DrawScope.drawCropFrame(crop: ImagesCropOverlay, f: ImagesCanvasFrame, ember: Color, paper: Color, document: Size?) {
    fun at(p: ImagesPoint) = Offset(f.left + p.x.toFloat() * f.scale, f.top + p.y.toFloat() * f.scale)
    val unit = 1.dp.toPx()
    val corners = moveCorners(crop.rect, crop.angle).map(::at)
    val frame = Path().apply { moveTo(corners[0].x, corners[0].y); corners.drop(1).forEach { lineTo(it.x, it.y) }; close() }
    if (document != null) {
        val dim = Path().apply {
            fillType = PathFillType.EvenOdd
            addRect(Rect(f.left, f.top, f.left + document.width * f.scale, f.top + document.height * f.scale))
            addPath(frame)
        }
        // style: exception (Document and canvas content: the image outside the crop frame dimmed by half)
        drawPath(dim, Color.Black.copy(alpha = 0.5f))
    }
    if (crop.dragging) {
        fun lerp(a: Offset, b: Offset, t: Float) = Offset(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t)
        for (t in listOf(1f / 3, 2f / 3)) {
            // style: exception (Document and canvas content: a rule-of-thirds line drawn over the image)
            drawLine(Color.White.copy(alpha = 0.7f), lerp(corners[0], corners[1], t), lerp(corners[3], corners[2], t), unit)
            // style: exception (Document and canvas content: a rule-of-thirds line drawn over the image)
            drawLine(Color.White.copy(alpha = 0.7f), lerp(corners[0], corners[3], t), lerp(corners[1], corners[2], t), unit)
        }
    }
    drawPath(frame, ember, style = Stroke(2 * unit))
    for ((handle, point) in ImagesCanvasGeometry.handles(crop.rect, crop.angle, (f.scale / density).toDouble())) {
        if (handle == ImagesHandle.Rotate) continue
        drawCircle(paper, 6 * unit, at(point))
        drawCircle(ember, 6 * unit, at(point), style = Stroke(2 * unit))
    }
}

/** The box's corners on the document, turned [angle] about its centre (top-left, top-right, bottom-right, bottom-left). */
internal fun moveCorners(rect: ImagesRect, angle: Double): List<ImagesPoint> {
    val r = angle * PI / 180; val c = cos(r); val s = sin(r)
    return listOf(rect.x to rect.y, rect.maxX to rect.y, rect.maxX to rect.maxY, rect.x to rect.maxY).map { (x, y) ->
        val dx = x - rect.midX; val dy = y - rect.midY
        ImagesPoint(rect.midX + dx * c - dy * s, rect.midY + dx * s + dy * c)
    }
}

private fun screen(p: VectorPoint, f: ImagesCanvasFrame) = Offset(f.left + p.x.toFloat() * f.scale, f.top + p.y.toFloat() * f.scale)

private fun DrawScope.drawLiveStroke(points: List<VectorPoint>, f: ImagesCanvasFrame, model: ImagesModel, paper: Color) {
    val width = max(1f, model.brushSize * f.scale)
    val color = if (model.erasing) paper.copy(alpha = 0.5f) else ImagesHex.parse(model.brushColor).copy(alpha = model.brushOpacity.coerceIn(0f, 1f))
    if (points.size == 1) { drawCircle(color, width / 2, screen(points[0], f)); return }
    val path = Path()
    screen(points[0], f).let { path.moveTo(it.x, it.y) }
    for (i in 1 until points.size) screen(points[i], f).let { path.lineTo(it.x, it.y) }
    drawPath(path, color, style = Stroke(width, cap = StrokeCap.Round, join = StrokeJoin.Round))
}

private fun marqueePath(first: VectorPoint, last: VectorPoint, f: ImagesCanvasFrame, ellipse: Boolean): Path {
    val a = screen(first, f); val b = screen(last, f)
    val rect = Rect(min(a.x, b.x), min(a.y, b.y), max(a.x, b.x), max(a.y, b.y))
    return Path().apply { if (ellipse) addOval(rect) else addRect(rect) }
}

/** The current selection's edge on screen (even-odd): the traced outline's closed rings, else the bounds; null with none. */
internal fun selectionPath(document: JSONObject?, f: ImagesCanvasFrame): Path? {
    if (document == null || !document.optBoolean("hasSelection")) return null
    fun at(x: Double, y: Double) = Offset(f.left + x.toFloat() * f.scale, f.top + y.toFloat() * f.scale)
    val path = Path().apply { fillType = PathFillType.EvenOdd }
    val outline = document.optJSONArray("selectionOutline")
    if (outline != null && outline.length() > 0) {
        var any = false
        for (r in 0 until outline.length()) {
            val ring = outline.optJSONArray(r) ?: continue
            if (ring.length() < 4) continue
            at(ring.getDouble(0), ring.getDouble(1)).let { path.moveTo(it.x, it.y) }
            // The last point repeats the first.
            var i = 2
            while (i + 1 < ring.length()) { at(ring.getDouble(i), ring.getDouble(i + 1)).let { path.lineTo(it.x, it.y) }; i += 2 }
            path.close(); any = true
        }
        if (any) return path
    }
    val bounds = document.optJSONArray("selectionBounds")?.takeIf { it.length() == 4 } ?: return null
    val o = at(bounds.getDouble(0), bounds.getDouble(1))
    path.addRect(Rect(o, Size(bounds.getDouble(2).toFloat() * f.scale, bounds.getDouble(3).toFloat() * f.scale)))
    return path
}

/** The selection's screen path, rebuilt only when the document, scale or origin changes (not on every stroke point). */
private class SelectionCache {
    private var document: JSONObject? = null
    private var frame: ImagesCanvasFrame? = null
    private var value: Path? = null
    fun path(document: JSONObject?, frame: ImagesCanvasFrame): Path? {
        val same = this.frame?.let { abs(it.scale - frame.scale) < 1e-6f && it.left == frame.left && it.top == frame.top } == true
        if (this.document === document && same) return value
        value = selectionPath(document, frame)
        this.document = document; this.frame = frame
        return value
    }
}
