package com.usesenko.app.ui.components

import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.horizontalDrag
import androidx.compose.foundation.gestures.awaitHorizontalTouchSlopOrCancellation
import androidx.compose.ui.input.pointer.changedToUp
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.geometry.Offset
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.setProgress
import com.usesenko.app.ui.theme.SenkoBorder
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import com.usesenko.app.ui.theme.SenkoOpacity


/**
 * Senko Style 1.0 labelled slider: the name leading, its value trailing, an ember active track and thumb on a `raised`
 * track, 4 dp drawn in a 48 dp touch height; name and value in `footnote`. [onValueChangeFinished] is for sliders that
 * commit when the drag ends. Disabled, the row dims to 0.4 and ignores drags. [showsLabel] false is the bare form for a
 * bar with no room for the name row (Photos' wide zoom): the track alone, the name and value still read by TalkBack.
 * [monospacedDigits] keeps a changing value from shifting (a measured value such as a percentage). [sliderTag] is the test
 * tag on the slider node itself (the node TalkBack and tests set the value on; a caller's [modifier] tag lands on the row).
 * [labelStyle] sets the name and value row's role where the slider sits among rows of a larger one (Photos' Levels and
 * Curves at `headline`'s regular form, Videos' forms at `body`); `footnote` by default.
 * [valueField] replaces the value text with the caller's own (a field where the person types an exact number: Videos'
 * forms); the slider still reads [valueText] to TalkBack. [fillFrom] fills the track from that value to the thumb rather
 * than from the start (a value either side of a centre, such as Videos' pan); the track then runs left to right in both
 * directions, as the centred form does. Pick [fillFrom] for a plain Material drag that only fills from a centre; pick the
 * centred overload (`origin`, `snap`, a tick at the centre) where the centre is a resting value the thumb snaps to.
 */
@OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
@Composable
fun SenkoSliderRow(
    label: String,
    value: Float,
    onValueChange: (Float) -> Unit,
    valueRange: ClosedFloatingPointRange<Float>,
    valueText: String,
    steps: Int = 0,
    onValueChangeFinished: () -> Unit = {},
    enabled: Boolean = true,
    modifier: Modifier = Modifier,
    showsLabel: Boolean = true,
    monospacedDigits: Boolean = false,
    sliderTag: String = "senko-slider",
    labelStyle: TextStyle = SenkoType.footnote,
    valueField: (@Composable () -> Unit)? = null,
    fillFrom: Float? = null,
) {
    Column(modifier.fillMaxWidth().alpha(if (enabled) 1f else SenkoOpacity.disabled)) {
        if (showsLabel) SliderLabelRow(label, valueText, monospacedDigits, labelStyle, valueField)
        val shown = value.coerceIn(valueRange)
        if (fillFrom == null) PlainSlider(label, shown, onValueChange, valueRange, valueText, steps, onValueChangeFinished, enabled, null, sliderTag)
        // A value either side of a centre is physical (pan's left is left): the track runs left to right in every direction.
        else com.usesenko.app.ui.direction.KeepLtr {
            PlainSlider(label, shown, onValueChange, valueRange, valueText, steps, onValueChangeFinished, enabled, fillFrom, sliderTag)
        }
    }
}

/** The plain form's slider: the 20 dp ember thumb in a 48 dp box, the 4 dp track filled from the start or from [fillFrom]. */
@OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
@Composable
private fun PlainSlider(
    label: String,
    shown: Float,
    onValueChange: (Float) -> Unit,
    valueRange: ClosedFloatingPointRange<Float>,
    valueText: String,
    steps: Int,
    onValueChangeFinished: () -> Unit,
    enabled: Boolean,
    fillFrom: Float?,
    sliderTag: String,
) {
    val colors = MaterialTheme.colorScheme
    // The thumb is a 48 dp box around the visible 20 dp circle, so the slider's own height (and touch target) is 48.
    Slider(
        value = shown, onValueChange = onValueChange, valueRange = valueRange, steps = steps,
        onValueChangeFinished = onValueChangeFinished, enabled = enabled,
        colors = SliderDefaults.colors(activeTrackColor = colors.primary,
            inactiveTrackColor = colors.surfaceContainerHigh, activeTickColor = Color.Transparent, inactiveTickColor = Color.Transparent),
        thumb = {
            Box(Modifier.size(SenkoControl.Slider.touchHeight).padding(SenkoSpace.s14).testTag("senko-slider-thumb").background(colors.primary, CircleShape))
        },
        track = {
            val span = valueRange.endInclusive - valueRange.start
            fun at(v: Float) = if (span <= 0f) 0f else ((v - valueRange.start) / span).coerceIn(0f, 1f)
            val fraction = at(shown)
            // Material already insets the track slot by half the thumb, so the fill ends at the thumb centre (tested).
            Box(Modifier.fillMaxWidth().height(SenkoControl.Slider.drawnTrack).testTag("senko-slider-track")
                .clip(CircleShape).background(colors.surfaceContainerHigh)) {
                if (fillFrom == null) Box(Modifier.fillMaxHeight().fillMaxWidth(fraction).testTag("senko-slider-fill").background(colors.primary))
                else BoxWithConstraints(Modifier.fillMaxSize()) {
                    // From [fillFrom] to the thumb, whichever comes first (physical: the caller keeps it left to right).
                    val from = minOf(at(fillFrom), fraction); val to = maxOf(at(fillFrom), fraction)
                    Box(Modifier.offset(x = maxWidth * from).width(maxWidth * (to - from)).fillMaxHeight().testTag("senko-slider-fill").background(colors.primary))
                }
            }
        },
        modifier = Modifier.heightIn(min = SenkoControl.Slider.touchHeight).testTag(sliderTag)
            .semantics { contentDescription = label; stateDescription = valueText },
    )
}

/**
 * The centred form: a value either side of [origin] (Photos' straighten, −45…45°). The track fills from [origin] toward
 * the value, with a tick at [origin]; it runs left to right in both directions, because the value's sign is physical
 * (a negative angle turns the image to the left). A tap sets the value when the finger lifts, a drag once it has moved
 * past the touch slop sideways (a vertical drag is left to the scroll around it); both land on [snap] of the point under
 * the finger. TalkBack sets the value through [snap] too. Name and value as the plain form, the value in monospaced digits.
 */
@Composable
fun SenkoSliderRow(
    label: String,
    value: Float,
    onValueChange: (Float) -> Unit,
    valueRange: ClosedFloatingPointRange<Float>,
    valueText: String,
    origin: Float,
    snap: (Float) -> Float = { it },
    enabled: Boolean = true,
    modifier: Modifier = Modifier,
) {
    val colors = MaterialTheme.colorScheme
    val change by rememberUpdatedState(onValueChange)
    val snapped by rememberUpdatedState(snap)
    val span = (valueRange.endInclusive - valueRange.start).takeIf { it > 0f } ?: 1f
    fun fraction(v: Float) = ((v.coerceIn(valueRange) - valueRange.start) / span)
    Column(modifier.fillMaxWidth().alpha(if (enabled) 1f else SenkoOpacity.disabled).semantics(mergeDescendants = true) {
        contentDescription = label; stateDescription = valueText
        progressBarRangeInfo = ProgressBarRangeInfo(value, valueRange)
        if (enabled) setProgress { target -> change(snapped(target.coerceIn(valueRange))); true }
    }) {
        SliderLabelRow(label, valueText, monospacedDigits = true, style = SenkoType.footnote)
        val thumb = SenkoControl.Slider.touchHeight - SenkoSpace.s14 * 2
        Box(Modifier.fillMaxWidth().height(SenkoControl.Slider.touchHeight).testTag("senko-slider").pointerInput(enabled, valueRange) {
            if (!enabled) return@pointerInput
            val inset = thumb.toPx() / 2
            fun at(x: Float) = snapped(valueRange.start + ((x - inset) / (size.width - inset * 2).coerceAtLeast(1f)).coerceIn(0f, 1f) * span)
            awaitEachGesture {
                val down = awaitFirstDown()
                val drag = awaitHorizontalTouchSlopOrCancellation(down.id) { moved, _ -> moved.consume(); change(at(moved.position.x)) }
                if (drag != null) horizontalDrag(drag.id) { moved -> change(at(moved.position.x)); moved.consume() }
                else {
                    // No sideways drag: a tap lands when the finger lifts; a scroll that took the gesture changes nothing.
                    val up = currentEvent.changes.firstOrNull { it.id == down.id }
                    if (up != null && up.changedToUp()) change(at(down.position.x))
                }
            }
        }) {
            Canvas(Modifier.fillMaxWidth().height(SenkoControl.Slider.touchHeight)) {
                val inset = thumb.toPx() / 2
                val width = size.width - inset * 2
                val cy = size.height / 2f
                val track = SenkoControl.Slider.drawnTrack.toPx()
                val start = inset + fraction(origin) * width
                val end = inset + fraction(value) * width
                drawLine(colors.surfaceContainerHigh, Offset(inset, cy), Offset(inset + width, cy), track, cap = StrokeCap.Round)
                drawLine(colors.primary, Offset(start, cy), Offset(end, cy), track, cap = StrokeCap.Round)
                val tick = SenkoSpace.s6.toPx()
                drawLine(colors.onSurfaceVariant, Offset(start, cy - tick), Offset(start, cy + tick), SenkoBorder.strong.toPx())
                drawCircle(colors.primary, inset, Offset(end, cy))
            }
        }
    }
}

/** The name leading and the value trailing, in [style] (`footnote` unless the caller's rows are larger). */
@Composable
private fun SliderLabelRow(label: String, valueText: String, monospacedDigits: Boolean, style: TextStyle,
                           valueField: (@Composable () -> Unit)? = null) {
    val colors = MaterialTheme.colorScheme
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Text(label, Modifier.weight(1f), style = style, color = colors.onSurface)
        if (valueField != null) valueField()
        else Text(valueText, Modifier.testTag("senko-slider-value"), style = if (monospacedDigits) style.copy(fontFeatureSettings = "tnum") else style,
            color = colors.onSurfaceVariant, maxLines = 1)
    }
}
