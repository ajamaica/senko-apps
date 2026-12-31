package com.usesenko.app.images.ui

import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.KeyboardArrowDown
import com.usesenko.app.ui.components.SenkoChipRole
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.components.SenkoChip
import com.usesenko.app.ui.components.SenkoMenu
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.layout.SubcomposeLayout
import androidx.annotation.StringRes
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.AddBox
import androidx.compose.material.icons.outlined.AdsClick
import androidx.compose.material.icons.outlined.AlignHorizontalCenter
import androidx.compose.material.icons.outlined.AutoFixOff
import androidx.compose.material.icons.outlined.Brush
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.CheckBoxOutlineBlank
import androidx.compose.material.icons.outlined.Colorize
import androidx.compose.material.icons.outlined.Crop32
import androidx.compose.material.icons.outlined.Crop54
import androidx.compose.material.icons.outlined.Crop169
import androidx.compose.material.icons.outlined.CropFree
import androidx.compose.material.icons.outlined.CropOriginal
import androidx.compose.material.icons.outlined.CropPortrait
import androidx.compose.material.icons.outlined.CropSquare
import androidx.compose.material.icons.outlined.IndeterminateCheckBox
import androidx.compose.material.icons.outlined.PanoramaFishEye
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.PointerType
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.decks.office.SlideCanvas
import com.usesenko.app.images.ImagesModel
import com.usesenko.app.images.ImagesState
import com.usesenko.app.images.ImagesTools
import com.usesenko.app.images.cropCanvas
import java.text.NumberFormat
import java.util.Locale
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import com.usesenko.app.ui.components.SenkoMenuItem

/** Where the image sits on the canvas: screen px per document pixel and the image's top-left corner. */
data class ImagesCanvasFrame(val scale: Float, val left: Float, val top: Float)

/**
 * The canvas's zoom math (pure; iOS twin: the statics of ImagesCanvasTools.swift). The model zoom is relative to the
 * fitted scale (1 = Fit); the real scale, one image pixel per dp at 100%, is `fitScale × zoom`.
 */
object ImagesCanvasZoom {
    const val MIN = 0.25f
    const val MAX = 16f
    /**
     * The floating toolbar's height (48) and its 12-dp margins: while the toolbar shows, the image fits above this band;
     * with no toolbar it fits the whole canvas ([bandDp]). iOS twin: ImagesCanvasTools.band.
     */
    const val BAND_DP = 72f

    /** The band the canvas reserves: the toolbar's while it shows, none otherwise. */
    fun bandDp(optionsShown: Boolean): Float = if (optionsShown) BAND_DP else 0f

    /** What stays in view above Ask Senko's sheet, however tall it is: a small picture still shows its light and color. */
    const val LEAST_SHOWN_DP = 64f

    /** The [band] with a sheet over the bottom [covered] of a canvas [height] tall (all px): the taller, less [least]. */
    fun band(band: Float, covered: Float, height: Float, least: Float): Float = maxOf(band, minOf(covered, height - least))

    /**
     * The model zoom after the Fit changes from [from] to [to] because the band came or went: fitted stays Fit (it refits);
     * any other zoom keeps the real scale it shows.
     */
    fun keepScale(zoom: Float, fitted: Boolean, from: Float, to: Float): Float =
        if (fitted || to <= 0f) zoom else clamp(zoom * from / to)

    enum class Step(val tag: String, val preset: Float?) {
        FIT("images.zoom.fit", null), PERCENT_50("images.zoom.50", 0.5f), PERCENT_100("images.zoom.100", 1f),
        PERCENT_200("images.zoom.200", 2f), OUT("images.zoom.out", null), IN("images.zoom.in", null),
    }
    val presets = listOf(Step.FIT, Step.PERCENT_50, Step.PERCENT_100, Step.PERCENT_200)

    fun clamp(zoom: Float): Float = zoom.coerceIn(MIN, MAX)

    /** The model zoom after [step]: in and out step ×1.5, Fit is 1, a preset is `preset / fitScale`; always 0.25…16. */
    fun zoom(step: Step, from: Float, fitScale: Float = 1f): Float = clamp(when (step) {
        Step.FIT -> 1f
        Step.IN -> from * 1.5f
        Step.OUT -> from / 1.5f
        else -> (step.preset ?: 1f) / max(fitScale, Float.MIN_VALUE)
    })

    /** The real scale as the toolbar shows it, in the locale's percent format ("200%", "200 %"). */
    fun percent(zoom: Float, fitScale: Float, locale: Locale = Locale.getDefault()): String = percent(fitScale * clamp(zoom), locale)

    fun percent(fraction: Float, locale: Locale = Locale.getDefault()): String =
        NumberFormat.getPercentInstance(locale).apply { maximumFractionDigits = 0 }.format(fraction.toDouble())

    /** How far a pinch moves the image so the point under the fingers stays put ([dx], [dy] from the image's centre). Slides' focalShift. */
    fun focalShift(dx: Float, dy: Float, from: Float, to: Float): Pair<Float, Float> =
        SlideCanvas.focalShift(dx.toDouble(), dy.toDouble(), from.toDouble(), to.toDouble()).let { (x, y) -> x.toFloat() to y.toFloat() }

    /**
     * A double tap fits only where a tap doesn't edit: never with Brush/Erase, Select, Paths, Text, Crop or Move (a tap picks a
     * layer), nor while the eyedropper is armed (its tap samples).
     */
    fun doubleTapFits(inspector: ImagesTools.Inspector, sampling: Boolean): Boolean = !sampling && inspector !in setOf(
        ImagesTools.Inspector.PAINT, ImagesTools.Inspector.SELECTION, ImagesTools.Inspector.PATHS, ImagesTools.Inspector.TEXT, ImagesTools.Inspector.MOVE,
        ImagesTools.Inspector.CROP)

    /** Screen px per document pixel at Fit: the image inside the canvas above the toolbar band, with a 5% margin. */
    fun fitScale(width: Float, height: Float, imageWidth: Int, imageHeight: Int, band: Float): Float {
        val room = room(height, band)
        return (min(width / imageWidth, room / imageHeight) * 0.9f).coerceAtLeast(0.0001f)
    }

    /** The height the image centres in: above the band, but never less than half the canvas (a very short canvas). */
    fun room(height: Float, band: Float): Float = max(height - band, height / 2)

    fun frame(width: Float, height: Float, imageWidth: Int, imageHeight: Int, band: Float, zoom: Float, panX: Float, panY: Float): ImagesCanvasFrame {
        val scale = fitScale(width, height, imageWidth, imageHeight, band) * zoom
        return ImagesCanvasFrame(scale, (width - imageWidth * scale) / 2 + panX, (room(height, band) - imageHeight * scale) / 2 + panY)
    }
}

/**
 * Palm rejection on the canvas: Slides' Android rule (SlideCanvas.start / panFingers; iOS twin: ImagesCanvasInput). A
 * finger edits unless a stylus is drawing; while the stylus draws, anything else that lands is a palm, ignored until it
 * lifts (also across strokes: a palm still resting when the next stroke starts stays a palm); the stylus landing on a
 * finger's stroke ends it uncommitted and draws instead; a second finger cancels the edit (a pinch). The canvas makes
 * every one of these decisions through [start] and [panPointers].
 */
object ImagesCanvasInput {
    fun pointer(type: PointerType): SlideCanvas.Pointer = SlideCanvas.pointer(type)

    /**
     * What a pointer landing does to the stroke. [tracking]: the pointer type of the stroke in progress (null: none, as
     * after a stroke ended while a palm rests); [sameTypeDown]: the pointers of [new]'s type down, not counting palms,
     * [new] included.
     */
    fun start(tracking: SlideCanvas.Pointer?, new: SlideCanvas.Pointer, sameTypeDown: Int): SlideCanvas.Start =
        SlideCanvas.start(tracking, new, sameTypeDown)

    /**
     * The pointers that pan and pinch, from those [down] (id and type): none while the stylus draws, never a palm. A stylus
     * that isn't drawing (a tool that doesn't edit) pans like a finger.
     */
    fun panPointers(down: List<Pair<Long, SlideCanvas.Pointer>>, palms: Set<Long>, stylusDrawing: Boolean): List<Long> =
        if (stylusDrawing) emptyList() else down.filter { (id, _) -> id !in palms }.map { it.first }
}

/**
 * The canvas's floating toolbar at its bottom edge: the open tool's options only (the zoom lives in the bar under the
 * canvas, ImagesCanvasBar), and nothing at all when the open tool has none. Select offers Rectangle/Ellipse and
 * New/Add/Subtract (two menus when [compact]); Brush reads out its size and opacity; Move its toggles; Crop its aspect and
 * size; while the eyedropper is armed the options give way to its Cancel. `surface` fill, `outlineVariant` stroke, radius
 * 12, 48-dp targets, no glass — Slides' SlidesCanvasTools. iOS twin: ImagesCanvasTools.swift (same ids).
 */
@Composable
internal fun ImagesCanvasTools(state: ImagesState, model: ImagesModel, compact: Boolean, modifier: Modifier = Modifier) {
    if (!hasOptions(state, model)) return
    // As iOS's ViewThatFits: Move's toggles carry their labels when the bar fits the canvas, else icons only.
    FitsOrElse(modifier, wide = { Bar(state, model, compact, labels = true) }, narrow = { Bar(state, model, compact, labels = false) })
}

/** Whether the open tool (or the armed eyedropper) has options for the floating toolbar. */
internal fun hasOptions(state: ImagesState, model: ImagesModel): Boolean =
    hasOptions(state.inspector, sampling = model.sampling != null, cropping = state.crop != null)

/** [hasOptions] as a rule: Select, Brush and Move always; Crop while its frame is up; anything while the eyedropper is armed. */
internal fun hasOptions(inspector: ImagesTools.Inspector, sampling: Boolean, cropping: Boolean): Boolean = sampling || inspector in setOf(
    ImagesTools.Inspector.SELECTION, ImagesTools.Inspector.PAINT, ImagesTools.Inspector.MOVE) ||
    (inspector == ImagesTools.Inspector.CROP && cropping)

@Composable
private fun Bar(state: ImagesState, model: ImagesModel, compact: Boolean, labels: Boolean) {
    val shape = RoundedCornerShape(SenkoRadius.md)
    val label = stringResource(R.string.images_canvas_tools)
    Row(Modifier.background(MaterialTheme.colorScheme.surface, shape).border(SenkoBorder.regular, MaterialTheme.colorScheme.outlineVariant, shape)
        .semantics { contentDescription = label }.testTag("images.canvas.tools"), verticalAlignment = Alignment.CenterVertically) {
        Capped {
            when {
                model.sampling != null -> Sampling(model)
                state.inspector == ImagesTools.Inspector.SELECTION -> if (compact) CompactSelection(model) else Selection(model)
                state.inspector == ImagesTools.Inspector.PAINT -> Brush(model)
                state.inspector == ImagesTools.Inspector.MOVE -> Move(model, labels)
                state.inspector == ImagesTools.Inspector.CROP && state.crop != null -> CropOptions(state, model)
            }
        }
    }
}

/**
 * Lays out [wide] when it fits the width it is given, else [narrow]. The fit is measured on an unplaced probe with no
 * semantics, so tests and TalkBack only ever see the one that is shown.
 */
@Composable
private fun FitsOrElse(modifier: Modifier, wide: @Composable () -> Unit, narrow: @Composable () -> Unit) {
    SubcomposeLayout(modifier) { constraints ->
        val loose = constraints.copy(minWidth = 0, minHeight = 0)
        val probe = subcompose("probe") { Box(Modifier.clearAndSetSemantics {}) { wide() } }
            .map { it.measure(loose.copy(maxWidth = Constraints.Infinity)) }
        val fits = probe.all { it.width <= constraints.maxWidth }
        val placeables = subcompose(fits) { if (fits) wide() else narrow() }.map { it.measure(loose) }
        val width = placeables.maxOfOrNull { it.width } ?: 0; val height = placeables.maxOfOrNull { it.height } ?: 0
        layout(width, height) { placeables.forEach { it.place(0, 0) } }
    }
}

private data class Option(val id: String, @StringRes val label: Int, val icon: ImageVector)
private val shapes = listOf(Option("rect", R.string.images_select_rect, Icons.Outlined.CropSquare),
    Option("ellipse", R.string.images_select_ellipse, Icons.Outlined.PanoramaFishEye))
private val modes = listOf(Option("replace", R.string.images_select_new, Icons.Outlined.CheckBoxOutlineBlank),
    Option("add", R.string.images_select_add, Icons.Outlined.AddBox),
    Option("subtract", R.string.images_select_subtract, Icons.Outlined.IndeterminateCheckBox))

private fun shapeOn(model: ImagesModel, option: Option) = (option.id == "ellipse") == model.selectEllipse

@Composable
private fun Selection(model: ImagesModel) {
    // Glyph-only Style chips as radio buttons: the choice is the selected (raised) one; TalkBack reads each label as a
    // radio button and whether it is selected.
    shapes.forEach { option ->
        SenkoChip(stringResource(option.label), option.icon, selected = shapeOn(model, option), onClick = { model.selectEllipse = option.id == "ellipse" },
            modifier = Modifier.testTag("images.canvas.tool.${option.id}"), showsLabel = false, role = SenkoChipRole.Radio)
    }
    Separator()
    modes.forEach { option ->
        SenkoChip(stringResource(option.label), option.icon, selected = model.selectMode == option.id, onClick = { model.selectMode = option.id },
            modifier = Modifier.testTag("images.canvas.tool.${option.id}"), showsLabel = false, role = SenkoChipRole.Radio)
    }
}

/** A narrow canvas: the shape and the mode as two menus, each showing its choice (items keep the same ids). */
@Composable
private fun CompactSelection(model: ImagesModel) {
    val shape = shapes.firstOrNull { shapeOn(model, it) } ?: shapes[0]
    val mode = modes.firstOrNull { it.id == model.selectMode } ?: modes[0]
    OptionMenu(stringResource(R.string.images_select_shape), shape, shapes, "images.canvas.tool.shape", { shapeOn(model, it) }) {
        model.selectEllipse = it.id == "ellipse"
    }
    OptionMenu(stringResource(R.string.images_select_mode), mode, modes, "images.canvas.tool.mode", { it.id == model.selectMode }) {
        model.selectMode = it.id
    }
}

/** A chip showing the current option's glyph and a ▾, opening a SenkoMenu of the options; TalkBack reads [label] and the choice. */
@Composable
// style: exception (Style composition: a SenkoChip with its chevron opening a SenkoMenu; draws nothing of its own)
private fun OptionMenu(label: String, current: Option, options: List<Option>, tag: String, on: (Option) -> Boolean, choose: (Option) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        val state = stringResource(current.label)
        SenkoChip(label, current.icon, selected = null, onClick = { open = true }, trailing = Icons.Outlined.KeyboardArrowDown, showsLabel = false,
            modifier = Modifier.semantics { stateDescription = state }.testTag(tag))
        SenkoMenu(open, { open = false }) {
            options.forEach { option ->
                val selected = on(option)
                SenkoMenuItem(
                    stringResource(option.label),
                    onClick = { open = false; choose(option) },
                    modifier = Modifier.testTag("images.canvas.tool.${option.id}"),
                    icon = option.icon,
                    selected = selected,
                )
            }
        }
    }
}

/** Brush's read-out: the brush (or eraser) glyph, its size and opacity. */
@Composable
private fun Brush(model: ImagesModel) {
    val text = stringResource(R.string.images_brush_readout, model.brushSize.toInt(), ImagesCanvasZoom.percent(model.brushOpacity))
    Row(Modifier.heightIn(min = 48.dp).padding(horizontal = 10.dp).semantics(mergeDescendants = true) { }.testTag("images.canvas.tool.brush"),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        val tint = MaterialTheme.colorScheme.onSurfaceVariant
        Icon(if (model.erasing) Icons.Outlined.AutoFixOff else Icons.Outlined.Brush, null, Modifier.size(SenkoIconSize.control), tint = tint)
        Text(text, color = tint, maxLines = 1, softWrap = false, style = MaterialTheme.typography.labelLarge.merge(TextStyle(fontFeatureSettings = "tnum")))
    }
}

/**
 * Move's options: Auto-Select (a tap picks the layer under it) and Snap (drags snap to the canvas and other layers), as toggles:
 * on is the ember fill and tint, off plain. [labels]: icon + label (when the bar fits), else icon only.
 */
@Composable
private fun Move(model: ImagesModel, labels: Boolean) {
    val on = stringResource(R.string.images_on); val off = stringResource(R.string.images_off)
    val autoSelect = stringResource(R.string.images_move_auto_select); val snap = stringResource(R.string.images_move_snap)
    // Switch chips: on is the raised chip; TalkBack hears a switch, on or off.
    val autoState = if (model.autoSelect) on else off
    SenkoChip(autoSelect, Icons.Outlined.AdsClick, selected = model.autoSelect, onClick = { model.autoSelect = !model.autoSelect },
        modifier = Modifier.semantics { stateDescription = autoState }.testTag("images.canvas.tool.autoSelect"), showsLabel = labels,
        role = SenkoChipRole.Switch)
    val snapState = if (model.snapEnabled) on else off
    SenkoChip(snap, Icons.Outlined.AlignHorizontalCenter, selected = model.snapEnabled, onClick = { model.snapEnabled = !model.snapEnabled },
        modifier = Modifier.semantics { stateDescription = snapState }.testTag("images.canvas.tool.snap"), showsLabel = labels,
        role = SenkoChipRole.Switch)
}

private val cropIcons = mapOf("free" to Icons.Outlined.CropFree, "original" to Icons.Outlined.CropOriginal, "1x1" to Icons.Outlined.CropSquare,
    "4x3" to Icons.Outlined.Crop54, "3x2" to Icons.Outlined.Crop32, "16x9" to Icons.Outlined.Crop169,
    "3x4" to Icons.Outlined.CropPortrait, "2x3" to Icons.Outlined.CropPortrait, "9x16" to Icons.Outlined.CropPortrait)

/** The aspect option's title: Free, Original, or the ratio ("4:3"). */
@Composable
private fun cropAspectTitle(key: String): String = when (key) {
    "free" -> stringResource(R.string.images_crop_aspect_free)
    "original" -> stringResource(R.string.images_crop_aspect_original)
    else -> key.split("x").let { stringResource(R.string.images_crop_ratio, it[0].toInt(), it[1].toInt()) }
}

/** Crop's options: the aspect menu (Free / Original / 1:1 / 4:3 / 3:2 / 16:9 / 3:4 / 2:3 / 9:16), then the frame's size in pixels. */
@Composable
private fun CropOptions(state: ImagesState, model: ImagesModel) {
    val draft = state.crop ?: return
    var open by remember { mutableStateOf(false) }
    val title = cropAspectTitle(draft.aspectKey)
    Box {
        // An action chip showing the aspect, with a ▾ opening the list; TalkBack reads "Aspect" and the choice.
        val aspect = stringResource(R.string.images_crop_aspect)
        SenkoChip(title, cropIcons[draft.aspectKey] ?: Icons.Outlined.CropFree, selected = null, onClick = { open = true }, trailing = Icons.Outlined.KeyboardArrowDown,
            modifier = Modifier.semantics { contentDescription = aspect; stateDescription = title }.testTag("images.crop.aspect"))
        SenkoMenu(open, { open = false }) {
            com.usesenko.app.images.ImagesCrop.aspects.forEach { aspect ->
                val current = aspect.key == draft.aspectKey
                SenkoMenuItem(
                    cropAspectTitle(aspect.key),
                    onClick = { open = false; model.setCropAspect(aspect.key) },
                    modifier = Modifier.testTag("images.crop.aspect.${aspect.key}"),
                    icon = cropIcons[aspect.key] ?: Icons.Outlined.CropFree,
                    selected = current,
                )
            }
        }
    }
    // The size ✓ will produce (a straightened frame is rounded and kept inside the canvas), not the unrounded frame.
    val (w, h) = state.cropCanvas()?.let { (cw, ch) -> com.usesenko.app.images.ImagesCrop.frame(draft, cw, ch) }?.let { it.width to it.height }
        ?: (draft.rect.w.roundToInt() to draft.rect.h.roundToInt())
    Text(stringResource(R.string.editor_dimensions, w, h),
        Modifier.heightIn(min = 48.dp).wrapContentHeight(Alignment.CenterVertically).padding(horizontal = 10.dp).testTag("images.crop.size"),
        color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, softWrap = false,
        style = MaterialTheme.typography.labelLarge.merge(TextStyle(fontFeatureSettings = "tnum")))
}

/** The armed eyedropper: "Tap a color ✕" cancels it. */
@Composable
private fun Sampling(model: ImagesModel) {
    // An action chip: the eyedropper glyph, "Tap a color" and a trailing ✕ that says a tap cancels it. Armed is a mode,
    // not a choice, so the chip announces no selected state.
    val cancel = stringResource(R.string.images_eyedropper_cancel)
    SenkoChip(stringResource(R.string.images_eyedropper_tap), Icons.Outlined.Colorize, selected = null, onClick = { model.sampling = null },
        trailing = Icons.Outlined.Close,
        modifier = Modifier.semantics { contentDescription = cancel }.testTag("images.eyedropper.cancel"), onClickLabel = cancel)
}

/** The toolbar's text stops growing at this font scale (glyphs are fixed dp), as Slides' toolbar. */
@Composable
private fun Capped(content: @Composable () -> Unit) {
    val density = LocalDensity.current
    CompositionLocalProvider(LocalDensity provides Density(density.density, min(density.fontScale, 1.3f)), content = content)
}

@Composable
private fun Separator() = Box(Modifier.width(1.dp).height(24.dp).background(MaterialTheme.colorScheme.outlineVariant))
