package com.usesenko.app.images.ui

import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.SenkoAdjustDialReadout
import com.usesenko.app.ui.components.SenkoAdjustRuler
import com.usesenko.app.ui.components.SenkoAdjustRulerForm
import com.usesenko.app.ui.components.SenkoAdjustRulerMetrics
import com.usesenko.app.ui.components.senkoAdjustable
import com.usesenko.app.ui.components.SenkoChip
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionButton
import androidx.annotation.StringRes
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.InvertColors
import androidx.compose.material.icons.outlined.KeyboardArrowDown
import androidx.compose.material.icons.outlined.PhotoFilter
import androidx.compose.material.icons.outlined.RestartAlt
import androidx.compose.material.icons.outlined.Tune
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.input.key.key
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.toggleableState
import androidx.compose.ui.state.ToggleableState
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.images.ImagesAdjustDial
import com.usesenko.app.images.ImagesAdjustLook
import com.usesenko.app.images.ImagesAdjustValues
import com.usesenko.app.images.ImagesModel
import com.usesenko.app.images.ImagesState
import com.usesenko.app.images.ImagesTools
import com.usesenko.app.images.activeLayerId
import com.usesenko.app.images.adjustBlocked
import com.usesenko.app.images.adjustEligible
import com.usesenko.app.images.roundAway
import java.text.NumberFormat
import java.util.Locale
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

// Adjust's first page (spec §4): the dials, the looks and "All adjustments", over the session in ImagesModel's Adjust
// section. Wide: one labelled row per dial, the looks as four tiles, then "All adjustments"; Reset and Apply in the section
// header. Phone and landscape: one of two pages at a time, never both stacked (the canvas keeps the screen): Dials (a
// scrolling row of round dials ending in "All adjustments", one large ruler for the active dial; the default) or Looks (the
// looks row ending in "All effects"), switched by the header's Looks toggle, both as tall as the taller page. Tabletop: the
// looks row above the dials when the flat half has room, else behind the Looks toggle. Reset and Done in the panel header.
// iOS twin: ImagesAdjustPanel.swift (the same ids as test tags, sizes, order and rules).

/** The panel's pure rules (iOS twin: ImagesAdjustPanel's statics; the same values). Sizes in dp. */
object ImagesAdjustPanelRules {
    /** The dial ring and its cell (Global Constraints), the look tile, the phone's ruler and the wide row (a 48 dp target). */
    const val RING = 44f
    const val CELL = 56f
    const val TILE = 64f
    const val RULER = 48f
    const val ROW_HEIGHT = 48f
    /** Gaps between the phone panel's rows, and the dial row's padding above and below (the board: 10 above, 4 below). */
    const val ROW_GAP = 6f
    const val DIAL_PADDING = 8f
    const val DIAL_PADDING_BOTTOM = 2f
    /** The knob's travel is inset this far from each end, so both ends stay reachable under a finger (SenkoAdjustRulerMetrics.inset). */
    const val INSET = 8f
    /** Where the dial and tile labels and the header's buttons stop growing (iOS: xxLarge); the rows scroll, the rings stay 44. */
    const val FONT_CAP = 1.3f

    /**
     * The value as the ring and the row show it (and TalkBack speaks it): a sign except at zero ("0"), U+2212 for minus;
     * Exposure to one decimal ("+0.4"), the others whole; Sharpen (one-sided, 0 to 200) unsigned. Locale digits, no grouping.
     */
    fun valueText(dial: ImagesAdjustDial, value: Double, locale: Locale = Locale.getDefault()): String {
        val decimals = if (dial == ImagesAdjustDial.EXPOSURE) 1 else 0
        val scale = if (dial == ImagesAdjustDial.EXPOSURE) 10.0 else 1.0
        val rounded = roundAway(value * scale) / scale
        if (rounded == 0.0) return "0"
        val format = NumberFormat.getNumberInstance(locale).apply {
            isGroupingUsed = false; minimumFractionDigits = decimals; maximumFractionDigits = decimals
        }
        val digits = format.format(abs(rounded))
        if (!dial.twoSided) return digits
        return (if (rounded > 0) "+" else "−") + digits
    }

    /** What one TalkBack step or arrow key moves: the dial's step, but never less than the shown precision (Exposure 0.1). */
    fun nudge(dial: ImagesAdjustDial): Double = if (dial == ImagesAdjustDial.EXPOSURE) 0.1 else dial.step

    /** The share of the ring's arc a value fills: toward its own end of the range (negative values the other way). */
    fun share(dial: ImagesAdjustDial, value: Double): Double {
        val end = if (value >= 0) dial.range.endInclusive else -dial.range.start
        return if (end > 0) min(1.0, abs(value) / end) else 0.0
    }

    /**
     * Whether the looks row sits above the dials: never on a phone (it has a Looks page of its own); on a tabletop when it
     * fits above the dials and the ruler in [available] (a label line [labelLine] tall under each ring and tile), else it
     * waits behind the Looks toggle.
     */
    fun phoneLooksInline(tabletop: Boolean, available: Float, labelLine: Float): Boolean {
        if (!tabletop) return false
        val controls = DIAL_PADDING + DIAL_PADDING_BOTTOM + RING + 4 + labelLine + ROW_GAP + RULER
        val looks = TILE + 4 + labelLine + ROW_GAP
        return controls + looks <= available
    }

    /** The value under [x] on a slider [width] wide (the knob's travel inset at each end): the live ruler's rule. */
    fun valueAt(x: Float, width: Float, dial: ImagesAdjustDial, inset: Float = INSET): Double =
        SenkoAdjustRulerMetrics.valueAt(x, width, dial.range, inset)

    /** Where [value] sits on a slider [width] wide: the live ruler's rule. */
    fun position(value: Double, width: Float, dial: ImagesAdjustDial, inset: Float = INSET): Float =
        SenkoAdjustRulerMetrics.position(value, width, dial.range, inset)

    /** The dial's name: the command tables' parameter labels; Sharpen uses its Effects title. */
    @StringRes fun labelRes(dial: ImagesAdjustDial): Int = when (dial) {
        ImagesAdjustDial.EXPOSURE -> R.string.images_param_exposure
        ImagesAdjustDial.BRIGHTNESS -> R.string.images_param_brightness
        ImagesAdjustDial.CONTRAST -> R.string.images_param_contrast
        ImagesAdjustDial.SATURATION -> R.string.images_param_saturation
        ImagesAdjustDial.VIBRANCE -> R.string.images_param_vibrance
        ImagesAdjustDial.SHARPEN -> R.string.images_cmd_filter_sharpen_sharpen
    }

    @StringRes fun lookRes(look: ImagesAdjustLook): Int = when (look) {
        ImagesAdjustLook.NONE -> R.string.images_adjust_look_none
        ImagesAdjustLook.WARM -> R.string.images_adjust_look_warm
        ImagesAdjustLook.COOL -> R.string.images_adjust_look_cool
        ImagesAdjustLook.MONO -> R.string.images_adjust_look_mono
    }
}

/**
 * A dial drag in progress (ruling 14): it remembers the session's values as it last left them. When they change from
 * outside meanwhile (an exit committed them, an outside write dropped them), the drag is over: it never applies the finger's
 * position again on top of the committed adjustment, and the slider follows the model. iOS twin: ImagesAdjustDrag.
 */
class ImagesAdjustDrag(val dial: ImagesAdjustDial, values: ImagesAdjustValues) {
    private var expected = values
    var ended = false
        private set
    private var last: Double? = null

    /** The finger moved to [value]: applied (not final) unless the drag is over. False once it is. */
    fun move(value: Double, model: ImagesModel): Boolean {
        if (!admits(model.state.value.adjust.values)) return false
        model.setAdjust(dial, value, final = false)
        expected = model.state.value.adjust.values
        last = value
        return true
    }

    /** The finger lifted: the last value lands as final (a full render). False when the drag was over already. */
    fun release(model: ImagesModel): Boolean {
        if (!admits(model.state.value.adjust.values)) return false
        last?.let { model.setAdjust(dial, it, final = true) }
        expected = model.state.value.adjust.values
        return true
    }

    private fun admits(values: ImagesAdjustValues): Boolean {
        if (!ended && values != expected) ended = true
        return !ended
    }
}

/** The panel's labels and buttons stop growing at [ImagesAdjustPanelRules.FONT_CAP]. */
@Composable
private fun CappedFont(content: @Composable () -> Unit) {
    val density = LocalDensity.current
    CompositionLocalProvider(LocalDensity provides Density(density.density, min(density.fontScale, ImagesAdjustPanelRules.FONT_CAP)), content = content)
}

/**
 * Adjust's panel. [wide]: the wide Properties' rows; [tabletop]: a tabletop's flat half (rather than a phone's pages), with
 * [available] dp of room for its content (the looks row joins the dials when both fit).
 */
@Composable
fun ImagesAdjustPanel(state: ImagesState, model: ImagesModel, wide: Boolean, tabletop: Boolean = false, available: Float = Float.POSITIVE_INFINITY) {
    // One drag at a time across the panel's sliders.
    var drag by remember { mutableStateOf<ImagesAdjustDrag?>(null) }
    val latestDrag by rememberUpdatedState(drag)
    fun endDrag() {
        val current = drag ?: return
        current.release(model)
        drag = null
        model.adjustDragEnded()
    }
    fun moveDrag(dial: ImagesAdjustDial, value: Double) {
        if (drag == null) {
            drag = ImagesAdjustDrag(dial, model.state.value.adjust.values)
            if (!wide && dial != model.state.value.adjust.active) model.setActiveAdjust(dial)
            // A dial drag holds the tiles with a hold of its own (its end never releases a canvas gesture's).
            model.adjustDragBegan()
        }
        val current = drag ?: return
        if (current.dial == dial) current.move(value, model)
    }
    // A fold or turn swaps the panel mid-drag: the last value lands as the drag's end.
    DisposableEffect(model) { onDispose { latestDrag?.let { it.release(model); model.adjustDragEnded() } } }
    // The tiles ask again on another canvas, layer or committed revision and when a gesture or dial drag starts or ends;
    // pending dial values never ask (a tile shows the look on the committed layer).
    LaunchedEffect(state.document?.optLong("canvasId"), state.activeLayerId(), state.identity?.revision, model.gestureTick, state.adjustEligible) {
        model.requestAdjustTiles()
    }
    val sliders = SliderActions(onDrag = ::moveDrag, onEnd = ::endDrag)
    Column(Modifier.fillMaxWidth()) {
        when {
            model.adjustListOpen -> AllAdjustmentsPage(state, model)
            state.adjustBlocked != null -> {
                // Ruling 15: the reason and the way to the full list, no dead dials.
                Row(Modifier.fillMaxWidth().padding(vertical = 8.dp).semantics(mergeDescendants = true) {}.testTag("images.adjust.ineligible"),
                    verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Outlined.Info, null, Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                    Spacer(Modifier.width(8.dp))
                    Text(stringResource(R.string.images_adjust_ineligible), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                AllAdjustmentsRow(model)
            }
            wide -> WideBody(state, model, sliders)
            tabletop -> {
                val line = with(LocalDensity.current) { MaterialTheme.typography.labelSmall.lineHeight.toDp().value }
                val inline = ImagesAdjustPanelRules.phoneLooksInline(tabletop = true, available = available, labelLine = line)
                Column(verticalArrangement = Arrangement.spacedBy(ImagesAdjustPanelRules.ROW_GAP.dp)) {
                    if (inline || model.adjustLooksOpen) LooksRow(state, model)
                    DialsPage(state, model, sliders)
                }
            }
            // One page at a time, the panel as tall as the taller page, so the canvas never jumps when the page changes.
            else -> OnePage(second = model.adjustLooksOpen, first = { DialsPage(state, model, sliders) }, secondContent = { LooksRow(state, model) })
        }
    }
}

/** The panel's slider callbacks (a drag's moves and its end). */
private class SliderActions(val onDrag: (ImagesAdjustDial, Double) -> Unit, val onEnd: () -> Unit)

/**
 * Lays out both pages, places only the shown one (the hidden one draws nothing and takes no touches or TalkBack focus), and
 * is as tall as the taller one.
 */
@Composable
private fun OnePage(second: Boolean, first: @Composable () -> Unit, secondContent: @Composable () -> Unit) {
    // An unplaced page stays in the semantics tree: the hidden one's are cleared so TalkBack and tests never find it.
    val hidden = Modifier.clearAndSetSemantics {}
    Layout(contents = listOf(
        { Box(if (second) hidden else Modifier) { first() } },
        { Box(if (second) Modifier else hidden) { secondContent() } },
    ), modifier = Modifier.fillMaxWidth()) { (a, b), constraints ->
        val loose = constraints.copy(minHeight = 0)
        val pa = a.map { it.measure(loose) }
        val pb = b.map { it.measure(loose) }
        val height = max(pa.maxOfOrNull { it.height } ?: 0, pb.maxOfOrNull { it.height } ?: 0).coerceIn(constraints.minHeight, constraints.maxHeight)
        layout(constraints.maxWidth.takeIf { it != Constraints.Infinity } ?: max(pa.maxOfOrNull { it.width } ?: 0, pb.maxOfOrNull { it.width } ?: 0), height) {
            (if (second) pb else pa).forEach { it.placeRelative(0, 0) }
        }
    }
}

// MARK: Wide

@Composable
private fun WideBody(state: ImagesState, model: ImagesModel, sliders: SliderActions) {
    val large = LocalDensity.current.fontScale >= ImagesAdjustPanelRules.FONT_CAP
    Column(Modifier.fillMaxWidth()) {
        ImagesAdjustDial.entries.forEach { dial -> WideRow(state, model, dial, sliders, stacked = large) }
        Row(Modifier.fillMaxWidth().padding(top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(R.string.images_adjust_looks), Modifier.weight(1f).semantics { heading() },
                style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.SemiBold, color = MaterialTheme.colorScheme.onSurfaceVariant)
            CappedFont {
                SenkoActionButton(stringResource(R.string.images_adjust_all_effects), Icons.Outlined.PhotoFilter, { model.inspector(ImagesTools.Inspector.EFFECTS) },
                    SenkoActionKind.Secondary, SenkoActionSize.Compact, modifier = Modifier.testTag("images.adjust.allEffects"))
            }
        }
        Row(Modifier.fillMaxWidth().padding(bottom = 8.dp), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            ImagesAdjustLook.entries.forEach { look -> LookTile(state, model, look) }
        }
        AllAdjustmentsRow(model)
    }
}

@Composable
private fun WideRow(state: ImagesState, model: ImagesModel, dial: ImagesAdjustDial, sliders: SliderActions, stacked: Boolean) {
    val value = state.adjust.values[dial]
    val label = stringResource(ImagesAdjustPanelRules.labelRes(dial))
    val text = ImagesAdjustPanelRules.valueText(dial, value, LocalConfiguration.current.locales[0])
    val readout = @Composable {
        Box(Modifier.widthIn(min = 46.dp).height(24.dp).background(MaterialTheme.colorScheme.surfaceContainerHigh, RoundedCornerShape(SenkoRadius.sm))
            .padding(horizontal = 6.dp).clearAndSetSemantics {}, contentAlignment = Alignment.Center) {
            Text(text, style = MaterialTheme.typography.labelMedium.copy(fontFeatureSettings = "tnum"), maxLines = 1)
        }
    }
    val slider = @Composable { modifier: Modifier ->
        AdjustSlider(model, dial, value, ruler = false, label = label, valueText = text, tag = "images.adjust.dial.${dial.id}", sliders = sliders, modifier = modifier)
    }
    if (stacked) Column(Modifier.fillMaxWidth()) {
        Row(Modifier.fillMaxWidth().clearAndSetSemantics {}, verticalAlignment = Alignment.CenterVertically) {
            Text(label, Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            readout()
        }
        slider(Modifier.fillMaxWidth())
    } else Row(Modifier.fillMaxWidth().heightIn(min = ImagesAdjustPanelRules.ROW_HEIGHT.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(label, Modifier.width(84.dp).clearAndSetSemantics {}, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant,
            maxLines = 1, overflow = TextOverflow.Ellipsis)
        Spacer(Modifier.width(8.dp))
        slider(Modifier.weight(1f))
        Spacer(Modifier.width(8.dp))
        readout()
    }
}

// MARK: Phone, landscape, tabletop

@Composable
private fun DialsPage(state: ImagesState, model: ImagesModel, sliders: SliderActions) {
    val active = state.adjust.active
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(ImagesAdjustPanelRules.ROW_GAP.dp)) {
        CappedFont {
            Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState())
                .padding(top = ImagesAdjustPanelRules.DIAL_PADDING.dp, bottom = ImagesAdjustPanelRules.DIAL_PADDING_BOTTOM.dp).testTag("images.adjust.dials"),
                horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.Top) {
                ImagesAdjustDial.entries.forEach { dial -> DialCell(state, model, dial) }
                AllAdjustmentsCell(model)
            }
        }
        val value = state.adjust.values[active]
        val text = ImagesAdjustPanelRules.valueText(active, value, LocalConfiguration.current.locales[0])
        AdjustSlider(model, active, value, ruler = true, label = stringResource(ImagesAdjustPanelRules.labelRes(active)), valueText = text,
            tag = "images.adjust.slider", sliders = sliders, modifier = Modifier.fillMaxWidth())
    }
}

/** A round dial: the value in a 44 dp ring filled to its share of the range, the name beneath; a tap makes it the ruler's. */
@Composable
private fun DialCell(state: ImagesState, model: ImagesModel, dial: ImagesAdjustDial) {
    val value = state.adjust.values[dial]
    val active = state.adjust.active == dial
    val set = value != 0.0
    val primary = MaterialTheme.colorScheme.primary
    val tint = if (active) primary else primary.copy(alpha = 0.6f)
    val line = MaterialTheme.colorScheme.outlineVariant
    val label = stringResource(ImagesAdjustPanelRules.labelRes(dial))
    val text = ImagesAdjustPanelRules.valueText(dial, value, LocalConfiguration.current.locales[0])
    val share = ImagesAdjustPanelRules.share(dial, value).toFloat()
    Column(Modifier.widthIn(min = ImagesAdjustPanelRules.CELL.dp).clip(RoundedCornerShape(SenkoRadius.md))
        .clickable(role = Role.Button) { model.setActiveAdjust(dial) }.padding(horizontal = 4.dp)
        .adjustable(model, dial, value, label, text)
        .semantics { selected = active }
        .testTag("images.adjust.dial.${dial.id}"), horizontalAlignment = Alignment.CenterHorizontally) {
        Box(Modifier.size(ImagesAdjustPanelRules.RING.dp).drawBehind {
            val stroke = 2.dp.toPx()
            if (active) drawCircle(primary.copy(alpha = 0.14f))
            drawCircle(if (active) primary else if (set) tint else line, radius = size.minDimension / 2 - stroke / 2, style = Stroke(stroke))
            if (set) {
                // The value's share of its side of the range, clockwise from the top (negative: anticlockwise).
                val inset = 1.5.dp.toPx() + stroke / 2
                scale(scaleX = if (value < 0) -1f else 1f, scaleY = 1f) {
                    drawArc(tint, startAngle = -90f, sweepAngle = 360f * share, useCenter = false, topLeft = Offset(inset, inset),
                        size = Size(size.width - inset * 2, size.height - inset * 2), style = Stroke(3.dp.toPx(), cap = StrokeCap.Round))
                }
            }
        }, contentAlignment = Alignment.Center) {
            // The Style readout: a long value (−100) shrinks to fit the ring (its documented fit rule).
            SenkoAdjustDialReadout(text, if (active) primary else MaterialTheme.colorScheme.onSurface)
        }
        Spacer(Modifier.height(4.dp))
        Text(label, style = MaterialTheme.typography.labelSmall, color = if (active) primary else MaterialTheme.colorScheme.onSurfaceVariant,
            maxLines = 1, softWrap = false)
    }
}

/** "All adjustments" closing the dial row: the same destination as the wide row. */
@Composable
private fun AllAdjustmentsCell(model: ImagesModel) {
    Column(Modifier.widthIn(min = ImagesAdjustPanelRules.CELL.dp).clip(RoundedCornerShape(SenkoRadius.md))
        .clickable(role = Role.Button) { model.adjustListOpen = true }.padding(horizontal = 4.dp).testTag("images.adjust.all"), horizontalAlignment = Alignment.CenterHorizontally) {
        Box(Modifier.size(ImagesAdjustPanelRules.RING.dp).background(MaterialTheme.colorScheme.surfaceContainerHigh, CircleShape), contentAlignment = Alignment.Center) {
            Icon(Icons.Outlined.Tune, null, Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.primary)
        }
        Spacer(Modifier.height(4.dp))
        Text(stringResource(R.string.images_adjust_all), style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
            maxLines = 1, softWrap = false)
    }
}

@Composable
private fun LooksRow(state: ImagesState, model: ImagesModel) {
    CappedFont {
        Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = 2.dp, vertical = 3.dp).testTag("images.adjust.looks.row"),
            horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            ImagesAdjustLook.entries.forEach { look -> LookTile(state, model, look) }
            // "All effects" closing the row (the wide header's button).
            Column(Modifier.clip(RoundedCornerShape(SenkoRadius.md)).clickable(role = Role.Button) { model.inspector(ImagesTools.Inspector.EFFECTS) }
                .semantics(mergeDescendants = true) {}.testTag("images.adjust.allEffects"), horizontalAlignment = Alignment.CenterHorizontally) {
                Box(Modifier.padding(3.dp).size(ImagesAdjustPanelRules.TILE.dp).background(MaterialTheme.colorScheme.surfaceContainerHigh, RoundedCornerShape(SenkoRadius.sm)),
                    contentAlignment = Alignment.Center) {
                    Icon(Icons.Outlined.PhotoFilter, null, Modifier.size(SenkoIconSize.large), tint = MaterialTheme.colorScheme.primary)
                }
                Spacer(Modifier.height(4.dp))
                Text(stringResource(R.string.images_adjust_all_effects), style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, softWrap = false)
            }
        }
    }
}

/** One look: the layer with the look applied (192 px; until it lands, the plain thumbnail), its name beneath. */
@Composable
private fun LookTile(state: ImagesState, model: ImagesModel, look: ImagesAdjustLook) {
    val chosen = state.adjust.values.look == look
    val layer = state.activeLayerId()
    val tiles by model.adjustTiles.shown.collectAsState()
    val thumbnails by model.thumbnails.images.collectAsState()
    val image = layer?.let { id -> tiles.second[look].takeIf { tiles.first == id && look != ImagesAdjustLook.NONE } ?: thumbnails[id] }
    val primary = MaterialTheme.colorScheme.primary
    val name = stringResource(ImagesAdjustPanelRules.lookRes(look))
    Column(Modifier.clip(RoundedCornerShape(SenkoRadius.md)).clickable(role = Role.Button) { model.setAdjustLook(look) }
        .semantics(mergeDescendants = true) { selected = chosen }.testTag("images.adjust.look.${look.id}"), horizontalAlignment = Alignment.CenterHorizontally) {
        // The chosen look's ring is chrome (the strong border); the tile under it is the layer's preview.
        Box(Modifier.then(if (chosen) Modifier.border(SenkoBorder.strong, primary, RoundedCornerShape(SenkoRadius.md)) else Modifier).padding(3.dp)
            .size(ImagesAdjustPanelRules.TILE.dp).clip(RoundedCornerShape(SenkoRadius.sm)).background(MaterialTheme.colorScheme.surfaceContainerHigh)
            .border(SenkoBorder.hairline, MaterialTheme.colorScheme.outlineVariant, RoundedCornerShape(SenkoRadius.sm))) {
            if (image != null) Image(image, null, Modifier.size(ImagesAdjustPanelRules.TILE.dp), contentScale = ContentScale.Crop)
        }
        Spacer(Modifier.height(4.dp))
        Text(name, style = MaterialTheme.typography.labelSmall, fontWeight = if (chosen) FontWeight.SemiBold else FontWeight.Normal,
            color = if (chosen) primary else MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, softWrap = false)
    }
}

/** "All adjustments": today's list and forms (Invert first), on the panel's own second page. */
@Composable
private fun AllAdjustmentsRow(model: ImagesModel) {
    ImagesListRow(Icons.Outlined.Tune, stringResource(R.string.images_adjust_all), Modifier.testTag("images.adjust.all"),
        onClick = { model.adjustListOpen = true })
}

/** The old Adjust list (Invert, then every `image.adjustments.*` command and its form), behind Back. Ids unchanged. */
@Composable
private fun AllAdjustmentsPage(state: ImagesState, model: ImagesModel) {
    // Back and Invert as iOS draws its panel actions (raised, icon then label, full width).
    Column(Modifier.fillMaxWidth().padding(bottom = 8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        ImagesPanelAction(stringResource(R.string.images_adjust_back), Icons.AutoMirrored.Outlined.ArrowBack, { model.adjustListOpen = false },
            Modifier.testTag("images.adjust.back"))
        ImagesPanelAction(stringResource(R.string.images_invert_colors), Icons.Outlined.InvertColors, { model.apply("""{"op":"invert"}""") },
            Modifier.testTag("images.operation.invert"), enabled = !state.busy)
    }
    ImagesCommandCatalog(state, model, prefix = "image.adjustments.")
}

// MARK: Shared pieces

/** TalkBack and keyboards for a dial: the Style adjust semantics with the dial's range and nudge. */
private fun Modifier.adjustable(model: ImagesModel, dial: ImagesAdjustDial, value: Double, label: String, text: String): Modifier =
    senkoAdjustable(label, text, value, dial.range, ImagesAdjustPanelRules.nudge(dial), { model.state.value.adjust.values[dial] }) { model.setAdjust(dial, it, final = true) }

/**
 * One dial's slider: the Style adjust ruler, the phone's large ruler or the wide row's slim track. The value follows the
 * finger's position along it; a vertical drag is left to the panel's scroll.
 */
@Composable
// style: exception (Style composition: the SenkoAdjustRuler with the dial's range, origin, nudge and Photos' drag callbacks; draws no control look of its own)
private fun AdjustSlider(model: ImagesModel, dial: ImagesAdjustDial, value: Double, ruler: Boolean, label: String, valueText: String, tag: String,
                         sliders: SliderActions, modifier: Modifier) {
    SenkoAdjustRuler(label, value, dial.range, valueText, onDrag = { sliders.onDrag(dial, it) }, onDragEnd = sliders.onEnd,
        onSet = { model.setAdjust(dial, it, final = true) }, modifier = modifier,
        form = if (ruler) SenkoAdjustRulerForm.Ruler else SenkoAdjustRulerForm.Slim, origin = if (dial.twoSided) 0.0 else null,
        nudge = ImagesAdjustPanelRules.nudge(dial), tag = tag, key = dial, latestValue = { model.state.value.adjust.values[dial] })
}

// MARK: Header

/**
 * Adjust's panel header: the tool's icon and title, then (on an eligible layer) the Looks toggle on a phone or a tabletop
 * whose looks row waits behind it, Reset, and Done (phone) or Apply (wide), then the existing close chevron. One row when it
 * fits; else the title and close on the first row and the actions right-aligned on a second. Tags: `images.panel.header`,
 * `images.panel.close`, `images.adjust.looks`, `images.adjust.reset`, `images.adjust.done`.
 */
@Composable
fun ImagesAdjustHeader(state: ImagesState, model: ImagesModel, wide: Boolean, tabletop: Boolean = false, available: Float = Float.POSITIVE_INFINITY) {
    val eligible = state.adjustEligible
    val idle = !state.adjust.isPending || state.busy
    val line = with(LocalDensity.current) { MaterialTheme.typography.labelSmall.lineHeight.toDp().value }
    val looks = !wide && !model.adjustListOpen && eligible && !ImagesAdjustPanelRules.phoneLooksInline(tabletop, available, line)
    val title = stringResource(R.string.images_tool_adjust)
    Layout(contents = listOf(
        {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(toolIcon("adjustments"), null, Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.primary); Spacer(Modifier.width(SenkoSpace.s8))
                Text(title, Modifier.semantics { heading() }, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        },
        {
            if (eligible) CappedFont {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(2.dp)) {
                    if (looks) {
                        val open = model.adjustLooksOpen
                        val on = stringResource(R.string.images_on); val off = stringResource(R.string.images_off)
                        SenkoChip(stringResource(R.string.images_adjust_looks), Icons.Outlined.PhotoFilter, selected = open,
                            onClick = { model.adjustLooksOpen = !open },
                            modifier = Modifier.semantics { role = Role.Switch; toggleableState = ToggleableState(open); stateDescription = if (open) on else off; selected = open }
                                .testTag("images.adjust.looks"))
                    }
                    SenkoActionButton(stringResource(R.string.images_adjust_reset), Icons.Outlined.RestartAlt, { model.resetAdjust() }, SenkoActionKind.Secondary,
                        SenkoActionSize.Compact, enabled = !idle, modifier = Modifier.testTag("images.adjust.reset"), dense = true)
                    SenkoActionButton(stringResource(if (wide) R.string.images_apply else R.string.images_adjust_done), Icons.Outlined.Check, { model.commitAdjust() },
                        SenkoActionKind.Primary, SenkoActionSize.Compact, enabled = !idle, modifier = Modifier.testTag("images.adjust.done"), dense = true)
                }
            }
        },
        {
            SenkoIconButton(Icons.Outlined.KeyboardArrowDown, stringResource(R.string.editor_close_panel), { model.inspector(ImagesTools.Inspector.NONE) },
                selected = null, modifier = Modifier.testTag("images.panel.close"))
        },
    ), modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp).testTag("images.panel.header")) { (titleM, actionsM, closeM), constraints ->
        val width = constraints.maxWidth
        val close = closeM.map { it.measure(Constraints()) }
        val closeW = close.maxOfOrNull { it.width } ?: 0
        val actions = actionsM.map { it.measure(Constraints(maxWidth = width)) }
        val actionsW = actions.maxOfOrNull { it.width } ?: 0
        val titleMin = titleM.maxOfOrNull { it.minIntrinsicWidth(Constraints.Infinity) } ?: 0
        val oneRow = titleMin + 8 + actionsW + closeW <= width
        val titles = titleM.map { it.measure(Constraints(maxWidth = max(0, width - closeW - (if (oneRow) actionsW + 8 else 0)))) }
        val titleH = titles.maxOfOrNull { it.height } ?: 0
        val closeH = close.maxOfOrNull { it.height } ?: 0
        val actionsH = actions.maxOfOrNull { it.height } ?: 0
        val minH = 48.dp.roundToPx()
        val firstRow = maxOf(minH, titleH, closeH, if (oneRow) actionsH else 0)
        val height = if (oneRow || actionsW == 0) firstRow else firstRow + actionsH
        layout(width, height) {
            titles.forEach { it.placeRelative(0, (firstRow - it.height) / 2) }
            close.forEach { it.placeRelative(width - closeW, (firstRow - it.height) / 2) }
            if (oneRow) actions.forEach { it.placeRelative(width - closeW - actionsW, (firstRow - it.height) / 2) }
            else actions.forEach { it.placeRelative(width - actionsW, firstRow) }
        }
    }
}

