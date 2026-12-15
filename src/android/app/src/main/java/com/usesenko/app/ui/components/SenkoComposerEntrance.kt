package com.usesenko.app.ui.components

import androidx.compose.animation.core.Animatable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.dp
import com.usesenko.app.ui.theme.LocalReduceMotion
import com.usesenko.app.ui.theme.SenkoMotion

/** One entrance per draft. Reduced motion shows the composer in place. */
fun Modifier.senkoComposerEntrance(draftKey: String, enabled: Boolean): Modifier = composed {
    val animate = enabled && !LocalReduceMotion.current
    val progress = remember(draftKey) { Animatable(if (animate) 0f else 1f) }
    val distance = with(LocalDensity.current) { 18.dp.toPx() }
    LaunchedEffect(draftKey) {
        if (animate) progress.animateTo(1f, SenkoMotion.tween(SenkoMotion.EMPHASIZED))
    }
    graphicsLayer {
        val fraction = progress.value
        alpha = 0.65f + 0.35f * fraction
        translationY = distance * (1f - fraction)
        scaleX = 0.97f + 0.03f * fraction
        scaleY = 0.97f + 0.03f * fraction
        transformOrigin = TransformOrigin(0.5f, 1f)
    }
}
