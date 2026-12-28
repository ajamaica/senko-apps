package com.usesenko.app.ui.components

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.EnterExitState
import androidx.compose.animation.ExperimentalAnimationApi
import androidx.compose.animation.SizeTransform
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.togetherWith
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.TextStyle
import com.usesenko.app.ui.theme.LocalReduceMotion
import com.usesenko.app.ui.theme.SenkoMotion
import java.text.NumberFormat

/** Which way a count moves when it changes. */
enum class SenkoRollDirection { Up, Down, None }

/** A larger number arrives upward, a smaller one downward. */
fun SenkoMotion.roll(old: Int, new: Int): SenkoRollDirection = when {
    new > old -> SenkoRollDirection.Up
    new < old -> SenkoRollDirection.Down
    else -> SenkoRollDirection.None
}

/** How a count is written: in the digits and grouping of the configuration's locale. */
@Composable
fun rememberSenkoCountFormat(): NumberFormat {
    val locale = LocalConfiguration.current.locales[0]
    return remember(locale) { NumberFormat.getIntegerInstance(locale) }
}

/**
 * A whole number in the locale's digits that rolls to its new value. The digits are tabular, so the ones that stay
 * do not shift. While two numbers are on screen only the arriving one is read. Under reduced motion the number is
 * replaced at once.
 *
 * [contentAlignment] is where the two numbers are held while the width changes from one to the other: the start for a
 * number in a line of text, the centre for one centred in its container.
 */
@OptIn(ExperimentalAnimationApi::class)
@Composable
fun SenkoRollingCount(
    value: Int,
    modifier: Modifier = Modifier,
    style: TextStyle = LocalTextStyle.current,
    color: Color = LocalContentColor.current,
    contentAlignment: Alignment = Alignment.TopStart,
) {
    val format = rememberSenkoCountFormat()
    val digits = style.copy(fontFeatureSettings = "tnum")
    if (LocalReduceMotion.current) {
        Text(format.format(value), modifier, color = color, style = digits, maxLines = 1, softWrap = false)
        return
    }
    AnimatedContent(
        targetState = value,
        modifier = modifier,
        contentAlignment = contentAlignment,
        transitionSpec = {
            // +1: the new number comes from below and the old one leaves upward; -1 is the reverse.
            val from = if (SenkoMotion.roll(initialState, targetState) == SenkoRollDirection.Down) -1 else 1
            val arrive = slideInVertically(SenkoMotion.tween(SenkoMotion.STANDARD)) { height -> from * height }
            val leave = slideOutVertically(SenkoMotion.tween(SenkoMotion.STANDARD)) { height -> -from * height }
            // Unclipped, so a wider number is whole while the width is still growing.
            (arrive + SenkoMotion.fadeIn()) togetherWith (leave + SenkoMotion.fadeOut()) using
                SizeTransform(clip = false) { _, _ -> SenkoMotion.tween(SenkoMotion.STANDARD) }
        },
        label = "rollingCount",
    ) { shown ->
        val leaving = transition.targetState == EnterExitState.PostExit
        Text(
            format.format(shown),
            if (leaving) Modifier.clearAndSetSemantics {} else Modifier,
            color = color,
            style = digits,
            maxLines = 1,
            softWrap = false,
        )
    }
}
