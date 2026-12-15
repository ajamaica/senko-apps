package com.usesenko.app.ui.components

import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.setProgress
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/** The adjust ruler's two looks. */
enum class SenkoAdjustRulerForm {
    /** The phone's large ruler: ticks every 12 dp, a centre mark, an ember fill from the origin and an ember bar knob. */
    Ruler,
    /** The wide row's slim track: an `outline` track, a small centre mark, the ember fill and an ink knob ringed in `surface`. */
    Slim,
}

/**
 * Senko Style 1.0 adjust ruler (Photos' Adjust dials): a 48 dp control whose value follows the finger's position along it
 * ([onDrag] on each move, [onDragEnd] when the finger lifts or the drag is cancelled). Only a horizontal drag moves it; a
 * vertical drag is left to the panel's scroll. The fill runs from [origin] (with a mark there: a two-sided value such as
 * Exposure) or, when it is null, from [valueRange]'s start. TalkBack hears [label] and [valueText] and sets the value through [onSet] (a final change); the
 * arrow keys step it by [nudge], also through [onSet], from [latestValue] (the caller's live value, so repeats faster
 * than a recomposition keep every step; the composed [value] when null). [tag] is the test tag; [key] restarts the
 * gesture when the control is handed another value (Photos' dial).
 */
@Composable
fun SenkoAdjustRuler(
    label: String,
    value: Double,
    valueRange: ClosedFloatingPointRange<Double>,
    valueText: String,
    onDrag: (Double) -> Unit,
    onDragEnd: () -> Unit,
    onSet: (Double) -> Unit,
    modifier: Modifier = Modifier,
    form: SenkoAdjustRulerForm = SenkoAdjustRulerForm.Ruler,
    origin: Double? = null,
    nudge: Double = 1.0,
    tag: String = "senko-adjust-ruler",
    key: Any? = label,
    latestValue: (() -> Double)? = null,
) {
    val colors = MaterialTheme.colorScheme
    val primary = colors.primary
    val line = colors.outlineVariant
    val track = colors.outline
    val mark = colors.onSurfaceVariant
    val ink = colors.onSurface
    // The knob's ring is the Style `surface` (Material's surfaceContainer; Material's own `surface` is the page).
    val surface = colors.surfaceContainer
    val current by rememberUpdatedState(value)
    val drag by rememberUpdatedState(onDrag)
    val end by rememberUpdatedState(onDragEnd)
    Box(modifier.height(SenkoControl.hitArea)
        .senkoAdjustable(label, valueText, value, valueRange, nudge, latestValue ?: { current }, onSet)
        .focusable()
        .pointerInput(key, valueRange) {
            val inset = SenkoAdjustRulerMetrics.inset.toPx()
            fun at(x: Float) = SenkoAdjustRulerMetrics.valueAt(x, size.width.toFloat(), valueRange, inset)
            detectHorizontalDragGestures(onDragStart = { drag(at(it.x)) }, onDragEnd = { end() }, onDragCancel = { end() }) { change, _ ->
                change.consume()
                drag(at(change.position.x))
            }
        }
        .drawBehind {
            val inset = SenkoAdjustRulerMetrics.inset.toPx()
            val w = size.width; val mid = size.height / 2
            val knob = SenkoAdjustRulerMetrics.position(current, w, valueRange, inset)
            val twoSided = origin != null
            val from = SenkoAdjustRulerMetrics.position(origin ?: valueRange.start, w, valueRange, inset)
            val fill = SenkoAdjustRulerMetrics.fill.toPx()
            val round = CornerRadius(fill / 2)
            if (form == SenkoAdjustRulerForm.Ruler) {
                val tickHeight = SenkoAdjustRulerMetrics.tick.toPx()
                var x = inset
                while (x <= w - inset + 0.5f) {
                    drawRect(line, Offset(x, mid - tickHeight / 2), Size(SenkoAdjustRulerMetrics.hairline.toPx(), tickHeight))
                    x += SenkoAdjustRulerMetrics.tickStep.toPx()
                }
                val centre = SenkoAdjustRulerMetrics.centreMark.toPx()
                if (twoSided) drawRect(mark, Offset(from - fill / 4, mid - centre / 2), Size(fill / 2, centre))
                drawRoundRect(primary, Offset(min(knob, from), mid - fill / 2), Size(abs(knob - from), fill), round)
                val bar = SenkoAdjustRulerMetrics.knobBar.toPx()
                drawRoundRect(primary, Offset(knob - fill / 2, mid - bar / 2), Size(fill, bar), round)
            } else {
                drawRoundRect(track, Offset(inset, mid - fill / 2), Size(max(0f, w - inset * 2), fill), round)
                val centre = SenkoAdjustRulerMetrics.slimMark.toPx()
                val hair = SenkoAdjustRulerMetrics.hairline.toPx()
                if (twoSided) drawRect(mark, Offset(from - hair / 2, mid - centre / 2), Size(hair, centre))
                drawRoundRect(primary, Offset(min(knob, from), mid - fill / 2), Size(abs(knob - from), fill), round)
                val radius = SenkoAdjustRulerMetrics.slimKnob.toPx()
                drawCircle(ink, radius, Offset(knob, mid))
                drawCircle(surface, radius, Offset(knob, mid), style = Stroke(hair))
            }
        }
        .testTag(tag))
}

/**
 * TalkBack and keyboards for an adjust control (the ruler, and a dial that shows the same value): [label], [valueText]
 * as the state, the range and `setProgress` through [onSet] (a final change), and the arrow keys stepping by [nudge] from
 * [latest] (read when the key lands; [value] when the caller passes none).
 */
fun Modifier.senkoAdjustable(label: String, valueText: String, value: Double, valueRange: ClosedFloatingPointRange<Double>, nudge: Double,
                             latest: () -> Double = { value }, onSet: (Double) -> Unit): Modifier =
    semantics {
        contentDescription = label
        stateDescription = valueText
        progressBarRangeInfo = ProgressBarRangeInfo(value.toFloat(), valueRange.start.toFloat()..valueRange.endInclusive.toFloat())
        setProgress { target -> onSet(target.toDouble()); true }
    }.onKeyEvent { event ->
        if (event.type != KeyEventType.KeyDown) return@onKeyEvent false
        val step = when (event.key) {
            Key.DirectionRight -> 1
            Key.DirectionLeft -> -1
            else -> return@onKeyEvent false
        }
        // From the live value ([latest]), not the composed one: a key repeat faster than a recomposition keeps every step.
        onSet(latest() + step * nudge)
        true
    }

/**
 * A dial's value inside its ring: `labelSmall` medium with tabular figures, at most `micro`. Fit rule: a long value
 * (−100) shrinks to fit the ring, down to 60% of `micro` (as iOS `.minimumScaleFactor(0.6)` on the same ring); it never
 * clips and never wraps.
 */
@Composable
fun SenkoAdjustDialReadout(text: String, color: Color, modifier: Modifier = Modifier) {
    BasicText(text, modifier.padding(horizontal = SenkoSpace.s4).testTag("senko-adjust-readout"), maxLines = 1,
        style = MaterialTheme.typography.labelSmall.copy(fontFeatureSettings = "tnum", fontWeight = FontWeight.Medium, color = color),
        autoSize = TextAutoSize.StepBased(minFontSize = SenkoType.readoutFloor,
            maxFontSize = SenkoType.micro.fontSize))
}

/** The ruler's drawn metrics and its value ↔ position rule (Photos' Adjust, unchanged). */
object SenkoAdjustRulerMetrics {
    /** Where the travel starts and ends inside the control's width. */
    val inset = 8.dp
    val tick = 16.dp
    val tickStep = 12.dp
    val hairline = 1.dp
    val centreMark = 24.dp
    val fill = 4.dp
    val knobBar = 34.dp
    val slimMark = 10.dp
    val slimKnob = 7.dp

    /** The value under [x] on a control [width] wide. */
    fun valueAt(x: Float, width: Float, range: ClosedFloatingPointRange<Double>, inset: Float): Double {
        val travel = max(1f, width - inset * 2)
        val fraction = ((x - inset) / travel).coerceIn(0f, 1f)
        return range.start + fraction * (range.endInclusive - range.start)
    }

    /** Where [value] sits on a control [width] wide. */
    fun position(value: Double, width: Float, range: ClosedFloatingPointRange<Double>, inset: Float): Float {
        val span = range.endInclusive - range.start
        val fraction = if (span > 0) ((value - range.start) / span).coerceIn(0.0, 1.0) else 0.0
        return inset + fraction.toFloat() * max(1f, width - inset * 2)
    }
}
