package com.usesenko.app.ui.components

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.EnterTransition
import androidx.compose.animation.ExitTransition
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.expandVertically
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.unit.LayoutDirection
import com.usesenko.app.ui.theme.LocalReduceMotion
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoMotion
import com.usesenko.app.ui.theme.senkoSpec

/**
 * The turn from pointing forward to pointing down. Forward is leftward in right-to-left, so it turns the other
 * way there.
 */
fun SenkoMotion.chevronDegrees(open: Boolean, rightToLeft: Boolean): Float = when {
    !open -> 0f
    rightToLeft -> -90f
    else -> 90f
}

/**
 * Content that opens downward from its top edge and closes back into it. Closed, it is not composed, so it takes
 * no taps and is not read. Under reduced motion it appears and disappears at once.
 */
@Composable
fun SenkoReveal(open: Boolean, modifier: Modifier = Modifier, content: @Composable () -> Unit) {
    val reduceMotion = LocalReduceMotion.current
    val closing = SenkoMotion.exitOf(SenkoMotion.EMPHASIZED)
    AnimatedVisibility(
        visible = open,
        modifier = modifier,
        enter = if (reduceMotion) {
            EnterTransition.None
        } else {
            expandVertically(SenkoMotion.tween(SenkoMotion.EMPHASIZED), expandFrom = Alignment.Top) +
                SenkoMotion.fadeIn(SenkoMotion.EMPHASIZED)
        },
        exit = if (reduceMotion) {
            ExitTransition.None
        } else {
            shrinkVertically(SenkoMotion.tween(closing), shrinkTowards = Alignment.Top) + SenkoMotion.fadeOut(closing)
        },
        label = "reveal",
    ) {
        // AnimatedVisibility would draw several children on top of each other.
        Column { content() }
    }
}

/**
 * The chevron of a row that opens: forward when closed, turned to point down when open. It is decoration: the
 * row that holds it states expanded or collapsed, so it has no description.
 */
@Composable
fun SenkoDisclosureChevron(open: Boolean, modifier: Modifier = Modifier) {
    val rightToLeft = LocalLayoutDirection.current == LayoutDirection.Rtl
    val degrees by animateFloatAsState(
        targetValue = SenkoMotion.chevronDegrees(open, rightToLeft),
        animationSpec = senkoSpec(if (open) SenkoMotion.EMPHASIZED else SenkoMotion.exitOf(SenkoMotion.EMPHASIZED)),
        label = "disclosureChevron",
    )
    Icon(
        Icons.AutoMirrored.Filled.KeyboardArrowRight,
        contentDescription = null,
        modifier = modifier.size(SenkoIconSize.control).graphicsLayer { rotationZ = degrees },
        tint = MaterialTheme.colorScheme.onSurfaceVariant,
    )
}
