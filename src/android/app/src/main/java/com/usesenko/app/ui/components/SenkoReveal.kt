package com.usesenko.app.ui.components

import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.expand
import androidx.compose.ui.semantics.collapse
import androidx.compose.ui.unit.Dp
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.EnterTransition
import androidx.compose.animation.ExitTransition
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.expandVertically
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.KeyboardArrowRight // direction: absolute (mirrored by mirrorInRtl)
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import com.usesenko.app.ui.direction.mirrorInRtl
import com.usesenko.app.ui.theme.LocalReduceMotion
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoMotion
import com.usesenko.app.ui.theme.senkoSpec

/**
 * The turn from pointing right to pointing down. The chevron is mirrored as a whole in right-to-left, so there it
 * turns the other way on screen, from pointing left.
 */
fun SenkoMotion.chevronDegrees(open: Boolean): Float = if (open) 90f else 0f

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
 *
 * @param size An icon size token ([SenkoIconSize]); any other size is refused.
 */
@Composable
fun SenkoDisclosureChevron(open: Boolean, modifier: Modifier = Modifier, size: Dp = SenkoIconSize.control) {
    SenkoIconSize.requireToken(size)
    val degrees by animateFloatAsState(
        targetValue = SenkoMotion.chevronDegrees(open),
        animationSpec = senkoSpec(if (open) SenkoMotion.EMPHASIZED else SenkoMotion.exitOf(SenkoMotion.EMPHASIZED)),
        label = "disclosureChevron",
    )
    Icon(
        // Turned first and mirrored after: a glyph that mirrors by itself would turn to point up in right-to-left.
        Icons.Filled.KeyboardArrowRight, // direction: absolute (mirrored by mirrorInRtl)
        contentDescription = null,
        modifier = modifier.size(size).mirrorInRtl().graphicsLayer { rotationZ = degrees },
        tint = MaterialTheme.colorScheme.onSurfaceVariant,
    )
}

/**
 * States whether the control that opens a [SenkoReveal] is open, and lets a screen reader open or close it. It goes
 * on the node that takes the tap.
 */
fun Modifier.senkoDisclosure(open: Boolean, onToggle: () -> Unit): Modifier = semantics {
    if (open) collapse { onToggle(); true } else expand { onToggle(); true }
}
