package com.usesenko.app.ui.editor

import com.usesenko.app.ui.theme.SenkoRadius
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import kotlin.math.roundToInt

/** A transform box handle. Photos draws all nine; Videos maps `VideoHandle` (corners + rotate) onto these 1:1. Declaration order is draw order (the rotate knob last). */
enum class EditorBoxHandle(val wire: String) {
    TopLeft("topLeft"), Top("top"), TopRight("topRight"), Right("right"), BottomRight("bottomRight"), Bottom("bottom"),
    BottomLeft("bottomLeft"), Left("left"), Rotate("rotate"),
    ;

    companion object {
        private val wires = entries.associateBy { it.wire }

        /** The handle another enum names by the same wire (Images' and Videos' handles map onto these 1:1). */
        fun byWire(wire: String): EditorBoxHandle? = wires[wire]
    }
}

/** A snap guide in the box's coordinate space (px): a dashed line at x or y along [span], or across the whole view when null. */
sealed interface EditorBoxGuide {
    data class Vertical(val x: Float, val span: ClosedFloatingPointRange<Float>? = null) : EditorBoxGuide
    data class Horizontal(val y: Float, val span: ClosedFloatingPointRange<Float>? = null) : EditorBoxGuide
}

/** The box's sizes in dp and its pure placement rule (unit-tested; iOS twin: `EditorTransformBox` statics). */
object EditorTransformBoxGeometry {
    const val OUTLINE_DP = 2f
    const val HANDLE_RADIUS_DP = 6f
    const val HANDLE_RING_DP = 2f
    /** Photos on Android has always drawn a 2-dp stem (iOS: 1 pt); kept so Photos does not change. */
    const val STEM_DP = 2f
    const val GUIDE_DP = 1f
    const val GUIDE_DASH_DP = 4f
    const val GUIDE_GAP_DP = 3f
    /** Photos on Android sets the chip's top edge 8 dp under the box (iOS centres it 22 pt under): a deliberate platform
     *  difference, which the Videos chip row keeps too. */
    const val CHIP_GAP_DP = 8f
    /** The paper halo under every ember line (1 dp each side, the paper token at 80%, so it follows dark mode) and the knob's paper ring, so the box reads on
     *  any picture (an ember outline vanishes on red). iOS twin: `haloWidth`, `haloOpacity`, `knobRing`. */
    const val HALO_DP = 1f
    const val HALO_ALPHA = 0.8f
    const val KNOB_RING_DP = 1.5f
    const val CHIP_PAD_H_DP = 6f
    const val CHIP_PAD_V_DP = 2f

    /** The chip's top-centre: [gap] px under the lowest corner, centred on the corners' horizontal extent. */
    fun chipTopCenter(corners: List<Offset>, gap: Float): Offset {
        if (corners.isEmpty()) return Offset.Zero
        return Offset((corners.minOf { it.x } + corners.maxOf { it.x }) / 2f, corners.maxOf { it.y } + gap)
    }
}

/** The size chip's text style; with [EditorTransformBoxGeometry.CHIP_PAD_H_DP] / `CHIP_PAD_V_DP` callers measure the chip. */
@Composable
fun editorChipTextStyle(): TextStyle = MaterialTheme.typography.labelSmall.merge(TextStyle(fontFeatureSettings = "tnum"))

/**
 * The transform box Photos and Videos draw over a selected layer: dashed 1-dp ember snap guides, a 2-dp ember outline
 * through [corners] (px, clockwise from top-left; a rotated box is any quad), 12-dp paper handles with a 2-dp ember ring,
 * the filled ember rotate knob on its stem from the top edge's midpoint, and an ember size chip under the lowest corner
 * (tagged [chipTag]; at [chipTopCenter] when the caller lays the chip out itself). A 1-dp paper halo runs under every
 * ember line and rings the knob. Coordinates are px in this composable's own space (it fills its parent). Draws only: no
 * pointer input, so touches reach what is under it. iOS twin: EditorTransformBox.swift.
 */
@Composable
fun EditorTransformBox(
    corners: List<Offset>, handles: Map<EditorBoxHandle, Offset>, guides: List<EditorBoxGuide>, chip: String?, chipTag: String,
    showsHandles: Boolean = true, modifier: Modifier = Modifier, chipTopCenter: Offset? = null,
) {
    val ember = MaterialTheme.colorScheme.primary
    val paper = MaterialTheme.colorScheme.surface
    val g = EditorTransformBoxGeometry
    val halo = paper.copy(alpha = g.HALO_ALPHA)
    Box(modifier.fillMaxSize()) {
        Canvas(Modifier.fillMaxSize()) {
            val unit = 1.dp.toPx()
            for (guide in guides) {
                val (a, b) = when (guide) {
                    is EditorBoxGuide.Vertical -> (guide.span ?: 0f..size.height).let { Offset(guide.x, it.start) to Offset(guide.x, it.endInclusive) }
                    is EditorBoxGuide.Horizontal -> (guide.span ?: 0f..size.width).let { Offset(it.start, guide.y) to Offset(it.endInclusive, guide.y) }
                }
                drawLine(halo, a, b, (g.GUIDE_DP + g.HALO_DP * 2) * unit)
                drawLine(ember, a, b, g.GUIDE_DP * unit, pathEffect = PathEffect.dashPathEffect(floatArrayOf(g.GUIDE_DASH_DP * unit, g.GUIDE_GAP_DP * unit)))
            }
            if (corners.size != 4) return@Canvas
            val outline = Path().apply { moveTo(corners[0].x, corners[0].y); corners.drop(1).forEach { lineTo(it.x, it.y) }; close() }
            drawPath(outline, halo, style = Stroke((g.OUTLINE_DP + g.HALO_DP * 2) * unit))
            drawPath(outline, ember, style = Stroke(g.OUTLINE_DP * unit))
            if (!showsHandles) return@Canvas
            handles[EditorBoxHandle.Rotate]?.let { knob ->
                val top = Offset((corners[0].x + corners[1].x) / 2, (corners[0].y + corners[1].y) / 2)
                drawLine(halo, top, knob, (g.STEM_DP + g.HALO_DP * 2) * unit)
                drawLine(ember, top, knob, g.STEM_DP * unit)
            }
            for (handle in EditorBoxHandle.entries) {
                val p = handles[handle] ?: continue
                if (handle == EditorBoxHandle.Rotate) {
                    drawCircle(ember, g.HANDLE_RADIUS_DP * unit, p)
                    drawCircle(halo, g.HANDLE_RADIUS_DP * unit, p, style = Stroke(g.KNOB_RING_DP * unit))
                } else {
                    drawCircle(paper, g.HANDLE_RADIUS_DP * unit, p)
                    drawCircle(ember, g.HANDLE_RADIUS_DP * unit, p, style = Stroke(g.HANDLE_RING_DP * unit))
                }
            }
        }
        if (chip != null && corners.isNotEmpty()) {
            val anchor = chipTopCenter ?: EditorTransformBoxGeometry.chipTopCenter(corners, with(LocalDensity.current) { g.CHIP_GAP_DP.dp.toPx() })
            Text(chip,
                Modifier.layout { measurable, _ ->
                    val placeable = measurable.measure(Constraints())
                    layout(0, 0) { placeable.place((anchor.x - placeable.width / 2f).roundToInt(), anchor.y.roundToInt()) }
                }.background(ember, RoundedCornerShape(SenkoRadius.sm)).padding(horizontal = g.CHIP_PAD_H_DP.dp, vertical = g.CHIP_PAD_V_DP.dp).testTag(chipTag),
                color = MaterialTheme.colorScheme.onPrimary, style = editorChipTextStyle(),
                maxLines = 1)
        }
    }
}
