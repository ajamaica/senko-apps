package com.usesenko.app.ui.chat

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.runtime.Composable
import androidx.compose.runtime.key
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import kotlin.math.min
import com.usesenko.app.ui.theme.SenkoMotion
import com.usesenko.app.ui.theme.senkoSpec

@Composable
fun AudioWaveformView(
    levels: List<Float>,
    modifier: Modifier = Modifier,
    barColor: Color,
    heightDp: Int = 28,
    barSpacingDp: Int = 2,
) {
    val amplitudes = levels.mapIndexed { index, sample ->
        key(index) {
            animateFloatAsState(
                targetValue = if (sample.isFinite()) sample.coerceIn(0f, 1f) else 0f,
                animationSpec = senkoSpec(SenkoMotion.QUICK), label = "voice-amplitude",
            ).value
        }
    }
    Canvas(modifier.fillMaxWidth().height(heightDp.coerceAtLeast(0).dp).clipToBounds()) {
        if (amplitudes.isEmpty() || size.width <= 0 || size.height <= 0) return@Canvas
        val gap = barSpacingDp.coerceAtLeast(0).dp.toPx()
        val width = ((size.width - gap * (amplitudes.size - 1)) / amplitudes.size).coerceAtLeast(1f)
        val floor = min(3.dp.toPx(), size.height)
        for (index in amplitudes.indices) {
            val height = floor + amplitudes[index] * (size.height - floor)
            val radius = min(width, height) / 2
            drawRoundRect(
                color = barColor,
                topLeft = Offset(index * (width + gap), (size.height - height) / 2),
                size = Size(width, height), cornerRadius = CornerRadius(radius, radius),
            )
        }
    }
}
