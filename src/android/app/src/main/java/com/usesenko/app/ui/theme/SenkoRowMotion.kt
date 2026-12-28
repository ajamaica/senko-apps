package com.usesenko.app.ui.theme

import androidx.compose.animation.core.FiniteAnimationSpec
import androidx.compose.foundation.lazy.LazyItemScope
import androidx.compose.foundation.lazy.grid.LazyGridItemScope
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.IntOffset

/**
 * The row pattern, for an item of a keyed lazy list: an added row fades in, a removed row fades out faster, and
 * the other rows move to their new places. Under reduced motion every change lands at once. [moves] is false
 * while rows are pushed by something other than rows leaving or arriving (a form opening inside one).
 */
@Composable
fun Modifier.senkoItemMotion(scope: LazyItemScope, moves: Boolean = true): Modifier {
    val specs = senkoItemSpecs()
    return with(scope) { animateItem(specs.fadeIn, specs.placement.takeIf { moves }, specs.fadeOut) }
}

/** The row pattern, for an item of a keyed lazy grid. */
@Composable
fun Modifier.senkoItemMotion(scope: LazyGridItemScope): Modifier {
    val specs = senkoItemSpecs()
    return with(scope) { animateItem(specs.fadeIn, specs.placement, specs.fadeOut) }
}

private class SenkoItemSpecs(
    val fadeIn: FiniteAnimationSpec<Float>,
    val placement: FiniteAnimationSpec<IntOffset>,
    val fadeOut: FiniteAnimationSpec<Float>,
)

@Composable
private fun senkoItemSpecs() = SenkoItemSpecs(
    fadeIn = senkoSpec(SenkoMotion.EMPHASIZED),
    placement = senkoSpec(SenkoMotion.EMPHASIZED),
    fadeOut = senkoSpec(SenkoMotion.STANDARD),
)
