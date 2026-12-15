package com.usesenko.app.videos

import com.usesenko.app.ui.theme.SenkoRadius
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Check
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.sp
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.editor.EditorBoxGuide
import com.usesenko.app.ui.editor.EditorBoxHandle
import com.usesenko.app.ui.editor.EditorGlyphs
import com.usesenko.app.ui.editor.EditorTip
import com.usesenko.app.ui.editor.EditorTransformBox
import com.usesenko.app.ui.editor.EditorTransformBoxGeometry
import com.usesenko.app.ui.editor.editorChipTextStyle
import java.text.NumberFormat
import kotlin.math.roundToInt
import com.usesenko.app.ui.theme.SenkoIconSize

/** The preview tool's pure layout rules (unit-tested). Units are whatever the caller passes (dp in tests, px on screen). */
object VideoPreviewOverlayLayout {
    /** The keyframe diamond's touch target and the gap between it and the chip, in dp. */
    const val DIAMOND_DP = 48f
    const val ROW_GAP_DP = 4f

    /** The chip row: its frame, the chip's centre and the diamond's centre (null for a locked layer: the chip alone). */
    data class ChipRow(val frame: Rect, val chip: Offset, val diamond: Offset?)

    /**
     * Lays the chip row (chip, [rowGap], [diamondSize] diamond) out inside [picture]: [gap] under the box, or [gap] above
     * it (above the rotate [knob] of [handleDiameter] when that is on top) when it would leave the picture's bottom; x is
     * centred on the box and clamped into the picture, y is clamped too. On screen [gap] is the Android Photos chip gap
     * (the row's top 8 dp under the box), where iOS centres its row 22 pt under: a deliberate platform difference. The
     * diamond keeps clear of every handle's [slop] circle (below).
     */
    fun chipRow(
        corners: List<Offset>, knob: Offset?, picture: Rect, chip: Size, diamond: Boolean,
        gap: Float, handleDiameter: Float, diamondSize: Float, rowGap: Float, slop: Float = VideoPreviewGeometry.HIT_SLOP.toFloat(),
    ): ChipRow {
        val height = maxOf(chip.height, if (diamond) diamondSize else 0f)
        val minX = corners.minOfOrNull { it.x } ?: 0f
        val maxX = corners.maxOfOrNull { it.x } ?: 0f
        val minY = corners.minOfOrNull { it.y } ?: 0f
        val maxY = corners.maxOfOrNull { it.y } ?: 0f
        fun clamp(v: Float, low: Float, high: Float) = if (low > high) (low + high) / 2 else v.coerceIn(low, high)
        /** The row with its top at [top], centred on [centreX], clamped into the picture. */
        fun row(centreX: Float, top: Float, diamond: Boolean): ChipRow {
            val width = chip.width + if (diamond) rowGap + diamondSize else 0f
            val height = maxOf(chip.height, if (diamond) diamondSize else 0f)
            val y0 = clamp(top, picture.top, picture.bottom - height)
            val left = clamp(centreX - width / 2, picture.left, picture.right - width)
            val frame = Rect(left, y0, left + width, y0 + height)
            val y = frame.center.y
            return ChipRow(frame, Offset(frame.left + chip.width / 2, y), if (diamond) Offset(frame.right - diamondSize / 2, y) else null)
        }
        var top = maxY + gap
        if (top + height > picture.bottom) {
            val knobTop = knob?.let { it.y - handleDiameter / 2 } ?: minY
            top = minOf(minY, knobTop) - gap - height
        }
        val centreX = (minX + maxX) / 2
        val preferred = row(centreX, top, diamond)
        if (!diamond) return preferred
        // The diamond is a button over the monitor's gesture, so it must never cover a handle's touch area (a [slop] circle
        // around each corner, spread as the handles spread, and the knob): a corner drag would press it instead of scaling,
        // and a corner tap would add a keyframe. When it would, the row moves below every handle's circle, else above it,
        // else sideways off the handles; when nothing fits, the chip shows alone (the forms keep the keyframes).
        val handles = VideoPreviewGeometry.handles(corners).values.toList() + listOfNotNull(knob)
        if (handles.isEmpty()) return preferred
        fun clear(row: ChipRow): Boolean {
            val c = row.diamond ?: return true
            val half = diamondSize / 2
            return handles.all { h ->
                val dx = maxOf(c.x - half - h.x, 0f, h.x - (c.x + half))
                val dy = maxOf(c.y - half - h.y, 0f, h.y - (c.y + half))
                kotlin.math.hypot(dx, dy) >= slop
            }
        }
        if (clear(preferred)) return preferred
        val below = row(centreX, handles.maxOf { it.y } + slop, true)
        if (clear(below)) return below
        val above = row(centreX, handles.minOf { it.y } - slop - height, true)
        if (clear(above)) return above
        val width = chip.width + rowGap + diamondSize
        val wanted = preferred.diamond?.x ?: preferred.frame.right
        val centres = handles.flatMap { listOf(it.x - slop - diamondSize / 2, it.x + slop + diamondSize / 2) }.sortedBy { kotlin.math.abs(it - wanted) }
        for (c in centres) {
            val shifted = row(c + diamondSize / 2 - width / 2, preferred.frame.top, true)
            if (clear(shifted)) return shifted
        }
        return row(centreX, top, false)
    }

    /** Locked layers get no handles; a clip whose Motion scales width and height apart gets no corners (one `scale`
     *  command would squash it), only the knob. */
    fun visibleHandles(handles: Map<VideoHandle, Offset>, editable: Boolean, scalable: Boolean): Map<VideoHandle, Offset> = when {
        !editable -> emptyMap()
        scalable -> handles
        else -> handles.filterKeys { it == VideoHandle.Rotate }
    }
}

/** Senko's ember as the dark theme has it (#FFAB7D, iOS `VideoTitleField.wellTint`): the inline title field's caret and
 *  selection on its black well. */
// style: exception (Camera and media overlays: the title well over the picture is black in both themes, so its caret keeps the dark theme's ember)
private val WELL_EMBER = Color(0xFFFFAB7D)

/** The chip's text: `W × H px`, `50%` while scaling, `45°` while rotating. */
@Composable
internal fun videoPreviewChipText(chip: VideoPreviewChip): String {
    val locale = LocalConfiguration.current.locales[0]
    return when (chip) {
        is VideoPreviewChip.Dimensions -> stringResource(R.string.editor_dimensions, chip.width, chip.height)
        is VideoPreviewChip.Percent -> NumberFormat.getPercentInstance(locale).apply { maximumFractionDigits = 0 }.format(chip.value / 100)
        is VideoPreviewChip.Degrees -> NumberFormat.getIntegerInstance(locale).format(Math.round(chip.value)) + "°" // l10n-ok: the degree sign
    }
}

/**
 * The paused preview's on-picture tool for the selected title layer or clip: the shared transform box (outline, four
 * corner handles, rotate knob, snap guides, size chip), the keyframe diamond beside the chip, and the item's motion path
 * when its position is animated; or, while Mask controls or Effect controls is open, the mask or the effect's
 * crosshairs. It draws only (the monitor's pointer input drives [VideoPreviewModel]); [view] is the monitor's size in dp.
 * iOS twin: VideoPreviewOverlay.swift.
 */
@Composable
internal fun VideoPreviewOverlay(model: VideosModel, view: Size) {
    val tool = model.previewTool
    val editing = model.titles.editing
    // Typing a title: its field over the box, no handles.
    if (editing != null && editing.inline && editing.quad.isNotEmpty() && !model.isPlaying) {
        VideoTitleField(model, view)
        return
    }
    if (tool.toolActive && tool.target?.isShape == true) {
        tool.sourceToView(view)?.let { VideoPreviewShapesLayer(model, it) }
        return
    }
    val item = tool.item
    val quad = tool.quad
    if (!tool.toolActive || item == null || quad == null) return
    val density = LocalDensity.current.density
    val ember = MaterialTheme.colorScheme.primary
    val halo = MaterialTheme.colorScheme.surface.copy(alpha = EditorTransformBoxGeometry.HALO_ALPHA)
    fun px(p: Offset) = Offset(p.x * density, p.y * density)
    val corners = tool.viewQuad(quad, view)
    val editable = !item.locked
    val handles = VideoPreviewOverlayLayout.visibleHandles(VideoPreviewGeometry.handles(corners), editable, tool.scalable(item))
    val chip = tool.chip?.let { videoPreviewChipText(it) }
    val measurer = rememberTextMeasurer()
    val chipStyle = editorChipTextStyle()
    val row = chip?.let { text ->
        val measured = measurer.measure(text, chipStyle).size
        val g = EditorTransformBoxGeometry
        val size = Size(measured.width / density + g.CHIP_PAD_H_DP * 2, measured.height / density + g.CHIP_PAD_V_DP * 2)
        VideoPreviewOverlayLayout.chipRow(corners, handles[VideoHandle.Rotate], tool.picture(view), size, editable, g.CHIP_GAP_DP,
            g.HANDLE_RADIUS_DP * 2, VideoPreviewOverlayLayout.DIAMOND_DP, VideoPreviewOverlayLayout.ROW_GAP_DP) to size
    }
    val picture = tool.picture(view)
    val drag = tool.drag
    val guides = drag?.guides.orEmpty().map {
        when (it) {
            is VideoGuide.Vertical -> EditorBoxGuide.Vertical((it.x * density).toFloat(), picture.top * density..picture.bottom * density)
            is VideoGuide.Horizontal -> EditorBoxGuide.Horizontal((it.y * density).toFloat(), picture.left * density..picture.right * density)
        }
    }
    Box(Modifier.fillMaxSize().clipToBounds()) {
        val path = tool.viewQuad(item.path, view)
        if (path.isNotEmpty()) {
            Canvas(Modifier.fillMaxSize()) {
                val unit = 1.dp.toPx()
                val line = Path().apply { path.forEachIndexed { i, p -> if (i == 0) moveTo(p.x * density, p.y * density) else lineTo(p.x * density, p.y * density) } }
                drawPath(line, halo, style = Stroke(unit * (1 + EditorTransformBoxGeometry.HALO_DP * 2)))
                drawPath(line, ember, style = Stroke(unit))
                for (p in path) {
                    drawCircle(halo, 3 * unit, px(p), style = Stroke(EditorTransformBoxGeometry.HALO_DP * 2 * unit))
                    drawCircle(ember, 3 * unit, px(p))
                }
            }
            val label = stringResource(R.string.videos_label_path)
            for (p in path) Mark(p, 6f, "videos.preview.path.dot", label)
        }
        // While scaling or rotating: a faint outline of where the box started and the pivot it turns about.
        if (drag != null && drag.kind != VideoTransformKind.Position) {
            val start = tool.viewQuad(item.quad, view).map(::px)
            val pivot = px(tool.viewPoint(item.pivot, view))
            Canvas(Modifier.fillMaxSize()) {
                val unit = 1.dp.toPx()
                if (start.size == 4) drawPath(Path().apply { moveTo(start[0].x, start[0].y); start.drop(1).forEach { lineTo(it.x, it.y) }; close() },
                    ember.copy(alpha = 0.3f), style = Stroke(unit))
                drawCircle(ember, 3 * unit, pivot)
                drawCircle(halo, 3 * unit, pivot, style = Stroke(EditorTransformBoxGeometry.KNOB_RING_DP * unit))
            }
        }
        val boxHandles = handles.mapNotNull { (h, p) -> EditorBoxHandle.byWire(h.wire)?.let { it to px(p) } }.toMap()
        val chipTop = row?.let { (r, size) -> px(Offset(r.chip.x, r.chip.y - size.height / 2)) }
        EditorTransformBox(corners.map(::px), boxHandles, guides, chip, "videos.preview.chip", showsHandles = editable, chipTopCenter = chipTop)
        // Invisible marks over the box and its handles, so TalkBack and tests can find them.
        val xs = corners.map { it.x }
        val ys = corners.map { it.y }
        val bounds = Rect(xs.min(), ys.min(), xs.max(), ys.max())
        val boxLabel = if (item.isLayer) item.text ?: item.name.orEmpty() else stringResource(R.string.videos_label_clip)
        val resources = androidx.compose.ui.platform.LocalContext.current.resources
        val menuRef = if (model.timeline.formOpen) null else model.timeline.clipRef(item.clip)
        Box(Modifier.offset { IntOffset((bounds.left * density).roundToInt(), (bounds.top * density).roundToInt()) }
            .size(bounds.width.coerceAtLeast(1f).dp, bounds.height.coerceAtLeast(1f).dp)
            .semantics { contentDescription = boxLabel; stateDescription = chip.orEmpty(); clipMenuActions(model, menuRef) { resources.getString(it) } }
            .testTag("videos.preview.box")) {
            // The clip's long-press menu (a hold lifted in place on the box), anchored to it.
            VideoClipMenu(model, VideoClipMenuTarget(item.clip, preview = true),
                tool.holdPoint?.let { androidx.compose.ui.unit.DpOffset((it.x - bounds.left).dp, (it.y - bounds.top).dp) })
        }
        val scaleLabel = stringResource(R.string.videos_fx_scale)
        val rotateLabel = stringResource(R.string.videos_fx_rotation)
        for ((h, p) in handles) Mark(p, 48f, "videos.preview.handle.${h.wire}", if (h == VideoHandle.Rotate) rotateLabel else scaleLabel)
        if (guides.isNotEmpty()) Box(Modifier.size(1.dp).testTag("videos.preview.guide"))
        row?.first?.diamond?.let { centre -> KeyframeButton(model, centre) }
    }
}

/** An invisible [sizeDp] square centred on [centre] (dp), tagged [tag] and labelled [label]. */
@Composable
private fun Mark(centre: Offset, sizeDp: Float, tag: String, label: String, isSelected: Boolean? = null, state: String? = null) {
    Box(Modifier.offset((centre.x - sizeDp / 2).dp, (centre.y - sizeDp / 2).dp).size(sizeDp.dp).semantics {
        contentDescription = label
        if (isSelected != null) selected = isSelected
        if (state != null) stateDescription = state
    }.testTag(tag))
}

/** The shapes' sizes (dp), as iOS's VideoPreviewShapes: 12 dp vertex dots, 8 dp tangent dots on 1 dp lines, 24 dp
 *  crosshairs with 2 dp arms and a 12 dp paper centre dot; marks (the touch targets TalkBack and tests find) are 48 dp. */
private object VideoShapeSizes {
    const val VERTEX = 12f
    const val TANGENT = 8f
    const val TANGENT_LINE = 1f
    const val CROSSHAIR = 24f
    const val CROSSHAIR_LINE = 2f
    const val CROSSHAIR_DOT = 12f
    const val MARK = 48f
}

/**
 * A mask (its path, 12 dp vertex dots, the selected vertex's 8 dp tangent handles on 1 dp lines) or an effect's point
 * parameters (24 dp crosshairs), drawn through the clip's matrix ([toView]: source px → view dp) in ember with a paper
 * halo. iOS twin: VideoPreviewShapes in VideoPreviewOverlay.swift.
 */
@Composable
private fun VideoPreviewShapesLayer(model: VideosModel, toView: VideoAffine) {
    val tool = model.previewTool
    val density = LocalDensity.current.density
    val ember = MaterialTheme.colorScheme.primary
    val paper = MaterialTheme.colorScheme.surface
    val g = EditorTransformBoxGeometry
    val halo = paper.copy(alpha = g.HALO_ALPHA)
    fun px(p: Offset) = Offset(p.x * density, p.y * density)
    Box(Modifier.fillMaxSize().clipToBounds()) {
        tool.mask?.let { mask ->
            val vertices = mask.vertices.map { it.mapped(toView) }
            val shown = tool.maskVertex?.takeIf { it in vertices.indices }
            Canvas(Modifier.fillMaxSize()) {
                val unit = 1.dp.toPx()
                val segments = VideoMaskGeometry.segments(vertices, mask.closed)
                val path = Path().apply {
                    segments.firstOrNull()?.let { px(it[0]).let { p -> moveTo(p.x, p.y) } }
                    for (s in segments) { val (c1, c2, end) = s.drop(1).map(::px); cubicTo(c1.x, c1.y, c2.x, c2.y, end.x, end.y) }
                    if (mask.closed && segments.isNotEmpty()) close()
                }
                drawPath(path, halo, style = Stroke((g.OUTLINE_DP + g.HALO_DP * 2) * unit))
                drawPath(path, ember, style = Stroke(g.OUTLINE_DP * unit))
                shown?.let { i ->
                    val v = vertices[i]
                    for (t in listOf(v.tIn, v.tOut)) {
                        if (!VideoMaskGeometry.showsTangent(t)) continue
                        val a = px(v.p)
                        val b = px(v.p + t)
                        drawLine(halo, a, b, (VideoShapeSizes.TANGENT_LINE + g.HALO_DP * 2) * unit)
                        drawLine(ember, a, b, VideoShapeSizes.TANGENT_LINE * unit)
                        drawCircle(halo, VideoShapeSizes.TANGENT / 2 * unit, b, style = Stroke(g.HALO_DP * 2 * unit))
                        drawCircle(ember, VideoShapeSizes.TANGENT / 2 * unit, b)
                    }
                }
                vertices.forEachIndexed { i, v ->
                    val p = px(v.p)
                    val r = VideoShapeSizes.VERTEX / 2 * unit
                    drawCircle(halo, r, p, style = Stroke((g.HANDLE_RING_DP + g.HALO_DP * 2) * unit))
                    // The selected vertex is filled ember; the others are paper with an ember ring (Photos' handles).
                    drawCircle(if (i == shown) ember else paper, r, p)
                    drawCircle(ember, r, p, style = Stroke(g.HANDLE_RING_DP * unit))
                }
            }
            // Invisible marks over the mask, its vertices and the shown tangents, for TalkBack and tests.
            if (vertices.isNotEmpty()) {
                val xs = vertices.map { it.p.x }
                val ys = vertices.map { it.p.y }
                val bounds = Rect(xs.min(), ys.min(), xs.max(), ys.max())
                val maskLabel = stringResource(R.string.videos_label_mask)
                Box(Modifier.offset { IntOffset((bounds.left * density).roundToInt(), (bounds.top * density).roundToInt()) }
                    .size(bounds.width.coerceAtLeast(1f).dp, bounds.height.coerceAtLeast(1f).dp)
                    .semantics { contentDescription = maskLabel }.testTag("videos.preview.mask.path"))
            }
            val handles = stringResource(R.string.videos_raw_handles)
            vertices.forEachIndexed { i, v ->
                val name = stringResource(R.string.videos_raw_vertex, i + 1)
                Mark(v.p, VideoShapeSizes.MARK, "videos.preview.mask.vertex.$i", name, isSelected = i == shown)
                if (i == shown) for ((handle, t) in listOf(VideoMaskHandle.In to v.tIn, VideoMaskHandle.Out to v.tOut)) {
                    if (VideoMaskGeometry.showsTangent(t)) Mark(v.p + t, VideoShapeSizes.MARK, "videos.preview.mask.${handle.wire}.$i", handles, state = name)
                }
            }
        }
        (tool.target as? VideoPreviewTarget.Point)?.let { target ->
            val params = tool.pointParams(target.clip, target.effect)
            val points = params.map { tool.pointValue(it)?.let(toView::apply) }
            Canvas(Modifier.fillMaxSize()) {
                val unit = 1.dp.toPx()
                val half = VideoShapeSizes.CROSSHAIR / 2 * unit
                for (point in points.filterNotNull().map(::px)) {
                    val arms = listOf(Offset(point.x - half, point.y) to Offset(point.x + half, point.y), Offset(point.x, point.y - half) to Offset(point.x, point.y + half))
                    for ((a, b) in arms) drawLine(halo, a, b, (VideoShapeSizes.CROSSHAIR_LINE + g.HALO_DP * 2) * unit)
                    for ((a, b) in arms) drawLine(ember, a, b, VideoShapeSizes.CROSSHAIR_LINE * unit)
                    // The grab point: a paper dot with an ember ring (the vertices' and Photos' handle language), clear on any footage.
                    val r = VideoShapeSizes.CROSSHAIR_DOT / 2 * unit
                    drawCircle(halo, r, point, style = Stroke((g.HANDLE_RING_DP + g.HALO_DP * 2) * unit))
                    drawCircle(paper, r, point)
                    drawCircle(ember, r, point, style = Stroke(g.HANDLE_RING_DP * unit))
                }
            }
            val effectId = tool.snapshotClip(target.clip)?.optJSONArray("effects").objects().getOrNull(target.effect)?.optString("effect").orEmpty()
            val infos = model.effectDefinition(effectId).optJSONArray("paramInfo").objects().associateBy { it.optString("id") }
            params.forEachIndexed { i, param ->
                val point = points[i] ?: return@forEachIndexed
                val label = infos[param]?.optString("label")?.let { videoEffectText(it, VideoEffectRole.LABEL) } ?: param
                Mark(point, VideoShapeSizes.MARK, "videos.preview.point.$param", label, isSelected = param == target.param)
            }
        }
    }
}

/** The diamond in the chip's row, right of the chip: adds or removes a keyframe at the playhead for the property the last
 *  gesture edited (filled when it has one there). */
@Composable
// style: exception (Camera and media overlays: a keyframe diamond drawn over the picture beside the transform chip)
private fun KeyframeButton(model: VideosModel, centre: Offset) {
    val tool = model.previewTool
    val filled = tool.hasKeyframe
    val label = stringResource(R.string.videos_form_keyframe)
    val size = VideoPreviewOverlayLayout.DIAMOND_DP
    Box(Modifier.offset((centre.x - size / 2).dp, (centre.y - size / 2).dp).size(size.dp)) {
        EditorTip(label) { tip ->
            // style: exception (Camera and media overlays: the keyframe diamond's control over the picture)
            IconButton(onClick = { tool.toggleKeyframe() }, enabled = !model.busy && tool.drag == null,
                modifier = Modifier.size(size.dp).then(tip).semantics { selected = filled }.testTag("videos.preview.keyframe")) {
                Box(Modifier.size(26.dp).background(MaterialTheme.colorScheme.surface, CircleShape), contentAlignment = Alignment.Center) {
                    Icon(if (filled) EditorGlyphs.KeyframeFilled else EditorGlyphs.Keyframe, label, Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.primary)
                }
            }
        }
    }
}

/** The inline title field's pure layout (dp), unit-tested. iOS twin: VideoTitleField in VideoPreviewOverlay.swift. */
object VideoTitleFieldLayout {
    const val DONE_DP = 44f
    const val INSET_DP = 8f
    const val TEXT_INSET_DP = 8f

    /** The field's text size (dp): the layer's size × its scale × the canvas-to-frame ([parent]) and frame-to-view ([fit])
     *  scales; the caller keeps it at least 12 sp. */
    fun fontSize(layerSize: Double, scale: Double, parent: VideoAffine, fit: Double): Double {
        val canvas = Math.sqrt(Math.abs(parent.a * parent.d - parent.b * parent.c))
        val points = layerSize * (scale / 100) * (if (canvas > 0) canvas else 1.0) * fit
        return if (points.isFinite()) points else 0.0
    }

    /** The field's frame: [width] × [height], anchored where the engine draws the text (its alignment point on the first
     *  baseline, [pivot]): left alignment starts there, centre centres on it, right ends at it; vertically the text sits
     *  around the baseline ([capHeight]). Clamped inside [picture]. */
    fun frame(pivot: Offset, align: Int, width: Float, height: Float, capHeight: Float, picture: Rect): Rect {
        val textWidth = width - DONE_DP - TEXT_INSET_DP
        val left = when (align) {
            1 -> pivot.x - TEXT_INSET_DP - textWidth / 2
            2 -> pivot.x - TEXT_INSET_DP - textWidth
            else -> pivot.x - TEXT_INSET_DP
        }
        fun clamp(v: Float, low: Float, high: Float) = if (low > high) (low + high) / 2 else v.coerceIn(low, high)
        val x = clamp(left, picture.left + INSET_DP, picture.right - INSET_DP - width)
        val y = clamp(pivot.y - capHeight / 2 - height / 2, picture.top, picture.bottom - height)
        return Rect(x, y, x + width, y + height)
    }
}

/**
 * A title typed on the preview: a field over the title's box (its text at the layer's size × the picture's scale, at
 * least 12 sp) anchored at the layer's alignment point, an ember outline on an opaque dark well so the rendered text under
 * it never shows through, and Done. The keyboard's Done or the ✓ ends the typing; so does a tap anywhere else on the
 * monitor (the monitor's tap, VideoPreviewModel). A new title opens with its placeholder selected.
 */
@Composable
// style: exception (Camera and media overlays: the inline title field typed on the picture, its text at the layer's size)
private fun VideoTitleField(model: VideosModel, view: Size) {
    val titles = model.titles
    val editing = titles.editing ?: return
    val tool = model.previewTool
    val density = LocalDensity.current
    val corners = tool.viewQuad(editing.quad, view)
    val picture = tool.picture(view)
    val item = tool.overlays.firstOrNull { it.isLayer && it.clip == editing.target.clip && it.layer == editing.target.layer }
    val fit = if (tool.overlayFrame.width > 0) picture.width.toDouble() / tool.overlayFrame.width else 0.0
    val layerSize = (titles.param(editing.target, "size") as? Number)?.toDouble() ?: 100.0
    val sizeDp = VideoTitleFieldLayout.fontSize(layerSize, item?.scale ?: 100.0, item?.parent ?: VideoAffine(emptyList()), fit).toFloat()
    val fontSize = with(density) { sizeDp.dp.toSp() }.let { if (it.value < VideoTitleModel.FIELD_MIN_SP) VideoTitleModel.FIELD_MIN_SP.sp else it }
    // style: exception (Camera and media overlays: the typed title, white on the black well over the picture)
    val style = TextStyle(color = Color.White, fontSize = fontSize)
    var value by remember(editing.session) { mutableStateOf(TextFieldValue(editing.text, if (editing.selectAll) TextRange(0, editing.text.length) else TextRange(editing.text.length))) }
    // The panel's Text field typed (the same session): show it here.
    LaunchedEffect(editing.text) { if (editing.text != value.text) value = TextFieldValue(editing.text, TextRange(editing.text.length)) }
    val measurer = rememberTextMeasurer()
    val measured = measurer.measure(value.text.ifEmpty { " " }, style)
    val typedDp = with(density) { measured.size.width.toDp().value }
    val lineDp = with(density) { measured.size.height.toDp().value }
    val box = Rect(corners.minOf { it.x }, corners.minOf { it.y }, corners.maxOf { it.x }, corners.maxOf { it.y })
    val g = VideoTitleFieldLayout
    val width = minOf(maxOf(picture.width - g.INSET_DP * 2, 80f), maxOf(box.width, typedDp + 24f, 80f) + g.DONE_DP)
    val height = maxOf(g.DONE_DP, lineDp + 12f)
    val pivot = item?.let { tool.viewPoint(it.pivot, view) } ?: Offset(box.left, box.bottom)
    val align = (titles.param(editing.target, "align") as? Number)?.toInt() ?: 0
    val frame = g.frame(pivot, align, width, height, with(density) { fontSize.toDp().value } * 0.7f, picture)
    val focus = remember { FocusRequester() }
    var focused by remember { mutableStateOf(false) }
    LaunchedEffect(editing.session) { focus.requestFocus() }
    val ember = MaterialTheme.colorScheme.primary
    val done = stringResource(R.string.editor_done)
    val label = stringResource(R.string.videos_label_text)
    Box(Modifier.fillMaxSize().clipToBounds()) {
        Row(Modifier.offset(frame.left.dp, frame.top.dp).size(frame.width.dp, frame.height.dp)
            // Opaque: the rendered title under it never shows through as a ghost.
            // style: exception (Camera and media overlays: the title's black well over the picture, the same in both themes)
            .background(Color.Black, RoundedCornerShape(SenkoRadius.sm))
            .border(EditorTransformBoxGeometry.OUTLINE_DP.dp, ember, RoundedCornerShape(SenkoRadius.sm)),
            verticalAlignment = Alignment.CenterVertically) {
            // The light (dark-theme) ember: the caret, the handles and the selection read on the black well in either theme.
            androidx.compose.runtime.CompositionLocalProvider(androidx.compose.foundation.text.selection.LocalTextSelectionColors provides
                androidx.compose.foundation.text.selection.TextSelectionColors(handleColor = WELL_EMBER, backgroundColor = WELL_EMBER.copy(alpha = 0.45f))) {
                BasicTextField(value, { next ->
                    value = next
                    titles.type(next.text)
                }, singleLine = true, textStyle = style.copy(textAlign = when (align) { 1 -> TextAlign.Center; 2 -> TextAlign.End; else -> TextAlign.Start }),
                    cursorBrush = SolidColor(WELL_EMBER),
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done), keyboardActions = KeyboardActions(onDone = { titles.end() }),
                    modifier = Modifier.weight(1f).padding(start = g.TEXT_INSET_DP.dp).focusRequester(focus)
                        .onFocusChanged { state ->
                            if (focused && !state.isFocused) titles.fieldBlurred()
                            focused = state.isFocused
                        }
                        .semantics { contentDescription = label }.testTag("videos.preview.titleField"))
            }
            EditorTip(done) { tip ->
                // style: exception (Camera and media overlays: the on-video title's Done over the picture)
                IconButton(onClick = { titles.end() }, modifier = tip.size(g.DONE_DP.dp).testTag("videos.preview.titleDone")) {
                    Box(Modifier.size(32.dp).background(ember, CircleShape), contentAlignment = Alignment.Center) {
                        Icon(Icons.Outlined.Check, done, Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.onPrimary)
                    }
                }
            }
        }
    }
}
