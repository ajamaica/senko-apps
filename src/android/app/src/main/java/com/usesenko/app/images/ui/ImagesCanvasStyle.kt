package com.usesenko.app.images.ui

import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoType

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Canvas
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.ImageShader
import androidx.compose.ui.graphics.Paint
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.ShaderBrush
import androidx.compose.ui.graphics.TileMode
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.testTag
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.images.ImagesTools
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * The canvas's own look: the pasteboard around the document and the checkerboard under transparent pixels are the editor's
 * only colours outside the theme roles. Mirrors src/shared/images/ui/canvas-colors.json (iOS twin: ImagesCanvasStyle.swift);
 * ImagesChromeTest keeps the two equal.
 */
object ImagesCanvasStyle {
    /** Light then dark, as `#RRGGBB`. */
    val hex: Map<String, List<String>> = mapOf(
        "pasteboard" to listOf("#E4DCCB", "#171512"),
        "checkerA" to listOf("#FFFFFF", "#3A3630"),
        "checkerB" to listOf("#E9E4DA", "#2F2B26"),
    )
    /** Checkerboard squares in dp on the canvas (the same on screen at every zoom), and in layer-row thumbnails. */
    const val SQUARE_DP = 8f
    const val THUMBNAIL_SQUARE_DP = 4f
    /** The document's drop shadow on the pasteboard: black at this opacity, this blur radius and y offset (dp). */
    const val SHADOW_OPACITY = 0.35f
    const val SHADOW_RADIUS_DP = 12f
    const val SHADOW_Y_DP = 4f

    @Immutable
    data class Palette(val pasteboard: Color, val checkerA: Color, val checkerB: Color)

    fun colors(dark: Boolean): Map<String, Color> = hex.mapValues { (_, pair) -> Color(0xFF000000 or pair[if (dark) 1 else 0].drop(1).toLong(16)) }

    private val light = colors(false).let { Palette(it.getValue("pasteboard"), it.getValue("checkerA"), it.getValue("checkerB")) }
    private val night = colors(true).let { Palette(it.getValue("pasteboard"), it.getValue("checkerA"), it.getValue("checkerB")) }
    fun palette(dark: Boolean): Palette = if (dark) night else light

    /** The palette of the theme in use (its surface's lightness says which: SenkoTheme follows the app's appearance setting). */
    @Composable
    fun palette(): Palette = palette(MaterialTheme.colorScheme.surface.luminance() < 0.5f)
}

/**
 * Whether the canvas shows the Add slot (iOS twin: ImagesBlankRule): a blank image is one layer with History empty (nothing
 * to undo or redo) whose picture is one flat colour or fully transparent. A photo just opened is also one layer with History
 * empty; the flat picture test keeps the slot off it.
 */
object ImagesBlankRule {
    fun isBlank(layerCount: Int, canUndo: Boolean, canRedo: Boolean, uniform: Boolean): Boolean =
        layerCount == 1 && !canUndo && !canRedo && uniform

    /**
     * Samples a 16 x 16 grid (x = i*w/16, y = j*h/16, integer division) of ARGB [pixels] (row-major, [width] wide) and
     * compares each to the first sample. Fully transparent pixels match each other whatever their RGB.
     */
    fun isUniform(pixels: IntArray, width: Int, height: Int): Boolean {
        if (width <= 0 || height <= 0 || pixels.size.toLong() < width.toLong() * height) return false
        return isUniform(width, height) { x, y -> pixels[y * width + x] }
    }

    /** [isUniform] reading each sample through [pixel] (a Bitmap's getPixel): no copy of a large picture. */
    fun isUniform(width: Int, height: Int, pixel: (Int, Int) -> Int): Boolean {
        if (width <= 0 || height <= 0) return false
        val first = pixel(0, 0)
        for (j in 0 until 16) for (i in 0 until 16) {
            val sample = pixel(i * width / 16, j * height / 16)
            if (sample ushr 24 == 0 && first ushr 24 == 0) continue
            if (sample != first) return false
        }
        return true
    }

    /**
     * The slot takes a tap only with no canvas tool open (none, or a panel-only tool); with Move, Select, Crop, Brush/Erase,
     * Text or Paths open it is drawn but the canvas gets the touch, so a stroke that starts on it draws.
     */
    fun slotTakesTouches(inspector: ImagesTools.Inspector): Boolean = inspector in setOf(
        ImagesTools.Inspector.NONE, ImagesTools.Inspector.ADJUST, ImagesTools.Inspector.EFFECTS, ImagesTools.Inspector.LAYERS,
        ImagesTools.Inspector.CHANNELS, ImagesTools.Inspector.COMMANDS)

    /**
     * The slot's width (dp) on a document of [width] × [height] dp on screen: 300 at most, 12 inside each side; null (no
     * slot) when the document is too small to hold it (narrower than 144 or lower than 96, as zoomed far out).
     */
    fun slotWidth(width: Float, height: Float): Float? = if (width < 144f || height < 96f) null else min(300f, width - 24f)

    /** The slot drops its second line on a document narrower than 220 dp or lower than 140 dp on screen. */
    fun slotCompact(width: Float, height: Float): Boolean = width < 220f || height < 140f
}

/**
 * The dashed ember slot centred on a blank document (iOS twin: ImagesBlankSlot). It only draws: the canvas's gesture
 * handler owns every touch on it and opens the Add menu for a single tap inside it (with no canvas tool open), so a pinch,
 * a pan, a double tap or a long press starting on it does what it does on the bare canvas, and with a canvas tool open a
 * stroke that starts on it draws. TalkBack activates it through [onClick] whenever it is shown. [compact] drops the
 * second line.
 */
@Composable
fun ImagesBlankSlot(compact: Boolean, onClick: () -> Unit, modifier: Modifier = Modifier) {
    val colors = MaterialTheme.colorScheme
    val label = stringResource(R.string.images_add_a_photo)
    Column(
        modifier.heightIn(min = 48.dp)
            .drawBehind {
                val radius = CornerRadius(12.dp.toPx())
                // The slot sits on the document's own pixels, whatever their colour: a surface under it keeps the words legible.
                drawRoundRect(colors.surface.copy(alpha = 0.94f), cornerRadius = radius)
                drawRoundRect(colors.primary.copy(alpha = 0.12f), cornerRadius = radius)
                val line = 1.5.dp.toPx()
                drawRoundRect(colors.primary, Offset(line / 2, line / 2), Size(size.width - line, size.height - line), radius,
                    style = Stroke(line, pathEffect = PathEffect.dashPathEffect(floatArrayOf(6.dp.toPx(), 4.dp.toPx()))))
            }
            .clearAndSetSemantics {
                contentDescription = label
                role = Role.Button
                onClick { onClick(); true }
                testTag = "images.canvas.addSlot"
            }
            .padding(horizontal = 12.dp, vertical = if (compact) 10.dp else 16.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Icon(Icons.Outlined.Add, null, Modifier.size(SenkoIconSize.large), tint = colors.primary)
        Text(label, style = SenkoType.emphasis(SenkoType.body),
            color = colors.onSurface, textAlign = TextAlign.Center, maxLines = 2)
        if (!compact) Text(stringResource(R.string.images_add_a_photo_detail), style = SenkoType.caption,
            color = colors.onSurfaceVariant, textAlign = TextAlign.Center, maxLines = 2)
    }
}

/**
 * The canvas's drawing kit for the document backing, built once per palette, edge colour and density: the checkerboard
 * as a repeated two-square tile ([square] px a side, checkerA ground with checkerB squares where row + column is even), so
 * any rect fills in one draw however many squares it holds, and the edge paint carrying the shadow.
 */
class ImagesCanvasBacking(val square: Int, palette: ImagesCanvasStyle.Palette, edge: Color, shadowRadius: Float, shadowY: Float) {
    val checker: ShaderBrush
    val edgePaint = android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG).apply {
        color = edge.toArgb()
        setShadowLayer(shadowRadius, 0f, shadowY, Color.Black.copy(alpha = ImagesCanvasStyle.SHADOW_OPACITY).toArgb())
    }
    init {
        val side = max(1, square)
        val tile = ImageBitmap(side * 2, side * 2)
        Canvas(tile).apply {
            drawRect(Rect(0f, 0f, side * 2f, side * 2f), Paint().apply { color = palette.checkerA })
            val b = Paint().apply { color = palette.checkerB }
            drawRect(Rect(0f, 0f, side.toFloat(), side.toFloat()), b)
            drawRect(Rect(side.toFloat(), side.toFloat(), side * 2f, side * 2f), b)
        }
        checker = ShaderBrush(ImageShader(tile, TileMode.Repeated, TileMode.Repeated))
    }
}

/** The backing kit for the theme in use: [ImagesCanvasStyle.SQUARE_DP] squares, the outline role's edge. */
@Composable
internal fun rememberCanvasBacking(): ImagesCanvasBacking {
    val palette = ImagesCanvasStyle.palette()
    val edge = MaterialTheme.colorScheme.outline
    val density = LocalDensity.current
    return remember(palette, edge, density) {
        with(density) {
            ImagesCanvasBacking(max(1, ImagesCanvasStyle.SQUARE_DP.dp.toPx().roundToInt()), palette, edge,
                ImagesCanvasStyle.SHADOW_RADIUS_DP.dp.toPx(), ImagesCanvasStyle.SHADOW_Y_DP.dp.toPx())
        }
    }
}

/**
 * What lies under the document's pixels (iOS twin: ImagesDocumentBacking), in canvas px: its 1 px edge (the outline role)
 * and drop shadow just outside it, and the checkerboard (squares a constant size on screen, anchored to the document's
 * top-left corner) inside it. Only the part near the viewport is drawn: zoomed in, the document can be tens of thousands
 * of px across.
 */
internal fun DrawScope.drawDocumentBacking(left: Float, top: Float, width: Float, height: Float, backing: ImagesCanvasBacking) {
    val document = Rect(left, top, left + width, top + height)
    val viewport = Rect(Offset.Zero, size)
    val margin = ImagesCanvasStyle.SHADOW_RADIUS_DP.dp.toPx() * 3 + ImagesCanvasStyle.SHADOW_Y_DP.dp.toPx()
    // One device pixel beyond the pixels on each side, under them, so only a 1 px ring shows outside them.
    val ring = document.inflate(1f).intersect(viewport.inflate(margin))
    if (ring.width > 0f && ring.height > 0f) drawIntoCanvas { it.nativeCanvas.drawRect(ring.left, ring.top, ring.right, ring.bottom, backing.edgePaint) }
    val inside = document.intersect(viewport)
    if (inside.width > 0f && inside.height > 0f) {
        // The shader's origin is the canvas's: translated to the document's corner, the squares stay anchored to it as it pans.
        translate(left, top) { drawRect(backing.checker, Offset(inside.left - left, inside.top - top), inside.size) }
    }
}
