package com.usesenko.app.ui.theme

import androidx.compose.animation.core.FiniteAnimationSpec
import androidx.compose.foundation.lazy.LazyItemScope
import androidx.compose.foundation.lazy.grid.LazyGridItemScope
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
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

/**
 * Whether the rows of a list slide to their new places: they do when the [rows] themselves change, and not when what is
 * [open] among them opens or closes in place, which would leave a row drawn over it.
 */
@Composable
fun rememberSenkoRowsMove(rows: Any, open: Any?): Boolean = remember { RowsMove() }.next(rows, open)

/** A plain holder: no state written during composition. */
private class RowsMove {
    private var rows: Any? = null
    private var open: Any? = null
    private var moves = true

    fun next(rows: Any, open: Any?): Boolean {
        if (rows != this.rows) moves = true else if (open != this.open) moves = false
        this.rows = rows
        this.open = open
        return moves
    }
}

/**
 * For a row of a list that can be reordered (`animateItemModifier` of a `ReorderableItem`): the library's own movement,
 * or none under reduced motion, where a row is at once in its new place. [moves] is as in [senkoItemMotion].
 */
@Composable
fun Modifier.senkoReorderMotion(scope: LazyItemScope, moves: Boolean = true): Modifier = when {
    LocalReduceMotion.current -> this
    moves -> with(scope) { animateItem() }
    else -> with(scope) { animateItem(placementSpec = null) }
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
