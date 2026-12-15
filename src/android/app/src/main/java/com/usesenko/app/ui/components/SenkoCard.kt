package com.usesenko.app.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoRadius

/**
 * Senko Style 1.0 card surface: `surface` fill, 1 dp `line` border, radius 12 (18 when [large]). [fill] replaces the
 * `surface` fill, for a promotion card on `promo` (Home's plan invitation), as iOS `fill:`. [accent] draws the one
 * border in `primary` (ember) instead of `line`, for a card that waits on the person (Code's approval card and its
 * banner, a server card that is ready to start).
 */
fun Modifier.senkoCard(large: Boolean = false, fill: Color? = null, accent: Boolean = false): Modifier = composed {
    val colors = MaterialTheme.colorScheme
    val shape = RoundedCornerShape(if (large) SenkoRadius.lg else SenkoRadius.md)
    this.clip(shape).background(fill ?: colors.surfaceContainer, shape)
        .border(SenkoBorder.regular, if (accent) colors.primary else colors.outlineVariant, shape)
}
