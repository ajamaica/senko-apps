package com.usesenko.app.ui.components

import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.usesenko.app.ui.theme.LocalReduceMotion
import com.usesenko.app.ui.theme.SenkoControl

/**
 * Senko Style 1.0 spinner: a 270 degree ember arc turning in a 20 dp box (16 small), 2 dp round stroke. It is drawn
 * here rather than by Material's indeterminate indicator, whose arc length is animated and can sit at a dot, so the
 * size and shape do not depend on the parent. Screen readers get indeterminate progress (the platform's own "in
 * progress" reading, no custom label). Under reduce motion it does not turn: it pulses its opacity slowly, so it does not
 * read as a hang.
 */
@Composable
fun SenkoSpinner(
    size: Dp = SenkoControl.Spinner.regular,
    color: Color = MaterialTheme.colorScheme.primary,
    modifier: Modifier = Modifier,
) {
    val turning = !LocalReduceMotion.current
    val transition = rememberInfiniteTransition(label = "senko-spinner")
    val angle = if (turning) {
        transition.animateFloat(0f, 360f, infiniteRepeatable(tween(SpinnerTurnMillis, easing = LinearEasing)), label = "angle").value
    } else 0f
    val pulse = if (turning) 1f else {
        transition.animateFloat(1f, SpinnerPulseLowAlpha,
            infiniteRepeatable(tween(SpinnerPulseMillis, easing = LinearEasing), RepeatMode.Reverse), label = "pulse").value
    }
    Canvas(
        modifier.size(size).alpha(pulse).semantics { progressBarRangeInfo = ProgressBarRangeInfo.Indeterminate },
    ) {
        val stroke = SenkoControl.Spinner.stroke.toPx()
        val inset = stroke / 2f
        drawArc(
            color = color, startAngle = angle - 90f, sweepAngle = SpinnerSweep, useCenter = false,
            topLeft = Offset(inset, inset), size = Size(this.size.width - stroke, this.size.height - stroke),
            style = Stroke(width = stroke, cap = StrokeCap.Round),
        )
    }
}

private const val SpinnerTurnMillis = 900
private const val SpinnerSweep = 270f
/** Reduce motion: one slow fade down and back every 2.4 s. */
private const val SpinnerPulseMillis = 1200
private const val SpinnerPulseLowAlpha = 0.35f

/**
 * Senko Style 1.0 indeterminate bar: the same 4 dp ember on a `raised` track, with no fraction (a page or a download
 * whose size is not known). A parent that is shorter sets the thickness (the browser's 2 dp strip under the address
 * bar). Screen readers hear indeterminate progress.
 */
@Composable
fun SenkoProgressBar(modifier: Modifier = Modifier) {
    if (LocalReduceMotion.current) {
        // Reduce motion: no sliding segment. The whole bar pulses its opacity slowly, as the spinner does, so it
        // does not read as finished or stuck.
        val pulse by rememberInfiniteTransition(label = "senko-bar").animateFloat(1f, SpinnerPulseLowAlpha,
            infiniteRepeatable(tween(SpinnerPulseMillis, easing = LinearEasing), RepeatMode.Reverse), label = "pulse")
        val ember = MaterialTheme.colorScheme.primary
        val track = MaterialTheme.colorScheme.surfaceContainerHigh
        Canvas(modifier.fillMaxWidth().height(SenkoControl.progressBarHeight).clip(CircleShape)
            .semantics { progressBarRangeInfo = ProgressBarRangeInfo.Indeterminate }) {
            drawRect(track)
            drawRect(ember.copy(alpha = ember.alpha * pulse))
        }
        return
    }
    LinearProgressIndicator(
        modifier = modifier.fillMaxWidth().height(SenkoControl.progressBarHeight).clip(CircleShape),
        color = MaterialTheme.colorScheme.primary,
        trackColor = MaterialTheme.colorScheme.surfaceContainerHigh,
        gapSize = 0.dp,
    )
}

/** Senko Style 1.0 determinate bar: 4 dp, ember on a `raised` track. */
@Composable
fun SenkoProgressBar(progress: () -> Float, modifier: Modifier = Modifier) {
    LinearProgressIndicator(
        progress = { progress().coerceIn(0f, 1f) },
        modifier = modifier.fillMaxWidth().height(SenkoControl.progressBarHeight).clip(CircleShape),
        color = MaterialTheme.colorScheme.primary,
        trackColor = MaterialTheme.colorScheme.surfaceContainerHigh,
        gapSize = 0.dp,
        drawStopIndicator = {},
    )
}
