package com.usesenko.app.ui.theme

import androidx.compose.animation.core.Animatable
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch

/** How long the item at [order] of a staggered entrance waits (ms); items after the sixth arrive with it. */
fun SenkoMotion.staggerDelay(order: Int): Int = order.coerceIn(0, STAGGER_MAX - 1) * STAGGER_STEP

/** Whether a screen's staggered entrance has run, so rows that come back into view do not arrive again. */
@Stable
class SenkoEntranceState(played: Boolean) {
    var played by mutableStateOf(played)
        private set

    fun markPlayed() {
        played = true
    }
}

private val EntranceSaver = Saver<SenkoEntranceState, Boolean>(save = { it.played }, restore = { SenkoEntranceState(it) })

/** The screen's entrance state. It is saved, so rotating, folding or returning to the app does not replay it. */
@Composable
fun rememberSenkoEntrance(): SenkoEntranceState =
    rememberSaveable(saver = EntranceSaver) { SenkoEntranceState(played = false) }

/** Low enough to draw nothing; at exactly zero Compose hides the item from screen readers. */
private const val WAITING_ALPHA = 0.001f

/**
 * The staggered entrance pattern: the item fades in and rises into place after the delay of its [order], the
 * first time only. It keeps its full size while it waits. Under reduced motion it is simply there.
 */
@Composable
fun Modifier.senkoEntrance(order: Int, state: SenkoEntranceState): Modifier {
    val reduceMotion = LocalReduceMotion.current
    val progress = remember(state) { Animatable(if (state.played || reduceMotion) 1f else 0f) }
    LaunchedEffect(progress, reduceMotion) {
        if (reduceMotion) {
            progress.snapTo(1f)
            state.markPlayed()
            return@LaunchedEffect
        }
        // A frame later, so the siblings composed in this pass still arrive.
        launch {
            withFrameNanos {}
            state.markPlayed()
        }
        // Not `state.played`: a sibling may have set it since this item was composed at the start.
        if (progress.value < 1f) {
            progress.animateTo(1f, SenkoMotion.tween(SenkoMotion.ENTRANCE, SenkoMotion.staggerDelay(order)))
        }
    }
    return graphicsLayer {
        alpha = progress.value.coerceAtLeast(WAITING_ALPHA)
        translationY = (1f - progress.value) * SenkoMotion.RISE.dp.toPx()
    }
}
