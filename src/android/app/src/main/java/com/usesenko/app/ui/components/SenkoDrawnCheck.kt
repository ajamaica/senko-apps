package com.usesenko.app.ui.components

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.size
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathMeasure
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.unit.Dp
import com.usesenko.app.ui.theme.LocalReduceMotion
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoMotion

/** How long the check takes to draw or leave, and how long it waits first (milliseconds). */
data class SenkoCheckDraw(val duration: Int, val delay: Int)

/** Arriving, the check draws after the row has answered the tap; leaving, it goes at once. Reduced motion shows the finished state. */
fun SenkoMotion.checkDraw(isOn: Boolean, reduceMotion: Boolean): SenkoCheckDraw = when {
    reduceMotion -> SenkoCheckDraw(duration = 0, delay = 0)
    isOn -> SenkoCheckDraw(duration = STANDARD, delay = QUICK)
    else -> SenkoCheckDraw(duration = QUICK, delay = 0)
}

/** The check's one stroke, from the short arm to the long one, as fractions of its box. */
fun senkoCheckPoints(): List<Offset> = listOf(Offset(0.21f, 0.52f), Offset(0.40f, 0.71f), Offset(0.79f, 0.31f))

/**
 * A check mark that draws itself when [checked] turns true, the same way round in right-to-left. It is decoration
 * with no accessibility node: the row that holds it states the selection.
 */
@Composable
fun SenkoDrawnCheck(
    checked: Boolean,
    modifier: Modifier = Modifier,
    size: Dp = SenkoIconSize.control,
    color: Color = MaterialTheme.colorScheme.primary,
) {
    val reduceMotion = LocalReduceMotion.current
    val draw = SenkoMotion.checkDraw(checked, reduceMotion)
    val progress = animateFloatAsState(
        if (checked) 1f else 0f,
        SenkoMotion.spec(draw.duration, reduceMotion, draw.delay),
        label = "checkDraw",
    )
    Spacer(
        modifier.size(size).drawWithCache {
            val points = senkoCheckPoints().map { Offset(it.x * this.size.width, it.y * this.size.height) }
            val check = Path().apply {
                moveTo(points.first().x, points.first().y)
                points.drop(1).forEach { lineTo(it.x, it.y) }
            }
            val measure = PathMeasure().apply { setPath(check, false) }
            val drawn = Path()
            val stroke = Stroke(width = this.size.width / 9, cap = StrokeCap.Round, join = StrokeJoin.Round)
            onDrawBehind {
                // Read here, so a frame of the animation only redraws.
                val fraction = progress.value
                if (fraction > 0f) {
                    drawn.reset()
                    measure.getSegment(0f, measure.length * fraction, drawn, true)
                    drawPath(drawn, color, style = stroke)
                }
            }
        },
    )
}
