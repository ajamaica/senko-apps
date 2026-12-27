package com.usesenko.app.ui.theme

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.interaction.InteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer

/** How a control looks while a finger is on it. */
data class SenkoPressValues(val scale: Float, val alpha: Float)

/** A pressed control shrinks and, when [dims], fades. Reduced motion drops the shrink and keeps the fade. */
fun SenkoMotion.press(pressed: Boolean, dims: Boolean, reduceMotion: Boolean): SenkoPressValues = SenkoPressValues(
    scale = if (pressed && !reduceMotion) PRESS_SCALE else 1f,
    alpha = if (pressed && dims) SenkoOpacity.pressed else 1f,
)

/**
 * The press pattern, driven by the control's [interactionSource]. It does not dim unless asked: the ripple already
 * marks a press on Android.
 */
@Composable
fun Modifier.senkoPress(interactionSource: InteractionSource, dims: Boolean = false): Modifier {
    val pressed by interactionSource.collectIsPressedAsState()
    val target = SenkoMotion.press(pressed, dims, LocalReduceMotion.current)
    val scale = animateFloatAsState(target.scale, senkoSpec(SenkoMotion.QUICK), label = "pressScale")
    val alpha = animateFloatAsState(target.alpha, senkoSpec(SenkoMotion.QUICK), label = "pressAlpha")
    return graphicsLayer {
        scaleX = scale.value
        scaleY = scale.value
        this.alpha = alpha.value
    }
}
