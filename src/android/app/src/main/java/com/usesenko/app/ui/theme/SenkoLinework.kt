package com.usesenko.app.ui.theme

import androidx.compose.foundation.Canvas
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.unit.dp

/** Quiet copper curves shared by onboarding and the subscription invitation. */
@Composable
fun SenkoLinework(modifier: Modifier = Modifier, broad: Boolean = false) {
    val color = MaterialTheme.colorScheme.primary.copy(alpha = 0.10f)
    Canvas(modifier) {
        if (broad) {
            repeat(6) { index ->
                val radius = (90 + index * 43).dp.toPx()
                drawOval(color.copy(alpha = 0.07f),
                    topLeft = androidx.compose.ui.geometry.Offset(size.width * 1.15f - radius, -140.dp.toPx() - radius * 0.72f),
                    size = androidx.compose.ui.geometry.Size(radius * 2, radius * 1.44f), style = Stroke(1.5.dp.toPx()))
            }
        } else repeat(9) { index ->
            val offset = index * 18.dp.toPx()
            val path = Path().apply {
                moveTo(size.width * 0.48f + offset, -30.dp.toPx())
                cubicTo(size.width * 0.26f + offset, size.height * 0.55f,
                    size.width * 0.92f + offset, size.height * 0.28f,
                    size.width + 30.dp.toPx(), size.height * 0.85f + offset)
            }
            drawPath(path, color, style = Stroke(width = 0.8.dp.toPx()))
        }
    }
}
