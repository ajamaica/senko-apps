package com.usesenko.app.ui.components

import android.os.SystemClock
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.dp
import com.usesenko.app.ui.theme.LocalReduceMotion
import com.usesenko.app.ui.theme.SenkoMotion
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** Whether a confirmation may start at [now]: false while one showing until [showingUntil] is still on screen. */
internal fun startsConfirmation(showingUntil: Long?, now: Long): Boolean = showingUntil == null || now >= showingUntil

/** Shows a short word in place of a button's label after its action, for [SenkoMotion.TOAST_SHORT], then returns. */
@Stable
class SenkoConfirmationState internal constructor(
    val word: String,
    private val durationMillis: Long,
    private val scope: CoroutineScope,
    /** The clock the guard reads, in milliseconds. */
    private val now: () -> Long = SystemClock::uptimeMillis,
) {
    /** When the word shown now is due to leave, on the [now] clock; null while the button shows its own label. */
    private var showingUntil by mutableStateOf<Long?>(null)

    /** True while the word is shown. */
    val showing: Boolean get() = showingUntil != null

    /** Starts showing. Ignored while already showing. */
    fun confirm() {
        val start = now()
        if (!startsConfirmation(showingUntil, start)) return
        val end = start + durationMillis
        showingUntil = end
        scope.launch {
            delay(durationMillis)
            // Only its own end: a tap accepted just before this timer fired has started another.
            if (showingUntil == end) showingUntil = null
        }
    }
}

/**
 * Confirm in place for a button that stays on screen, such as Copy: give the state to the `confirmation` of a
 * [SenkoActionButton] or [SenkoIconButton] and call [SenkoConfirmationState.confirm] when the action has happened.
 * [word] is already in the app's language. A new [word] makes a new state, so a confirmation showing under the old word
 * ends. Two buttons given the same state both show the word.
 */
@Composable
fun rememberSenkoConfirmation(word: String, durationMillis: Long = SenkoMotion.TOAST_SHORT.toLong()): SenkoConfirmationState =
    rememberSenkoConfirmation(word, durationMillis, SystemClock::uptimeMillis)

/** [rememberSenkoConfirmation] with its guard reading [now], for a test that drives the clock. */
@Composable
internal fun rememberSenkoConfirmation(
    word: String,
    durationMillis: Long = SenkoMotion.TOAST_SHORT.toLong(),
    now: () -> Long,
): SenkoConfirmationState {
    val scope = rememberCoroutineScope()
    return remember(word, durationMillis, scope) { SenkoConfirmationState(word, durationMillis, scope, now) }
}

/**
 * A button's label and its confirmation, stacked: the pair takes the wider and the taller of the two, so the button
 * does not change size when one gives way to the other. Each moves half of [SenkoMotion.RISE] as it fades; under
 * reduced motion it only fades. [layer] draws one of them on the modifier given, which hides the other from
 * accessibility. The button that holds them is the live region, as the word has no accessibility node of its own.
 */
@Composable
internal fun SenkoConfirmationSwap(
    confirmed: Boolean,
    layer: @Composable (isConfirmation: Boolean, shown: Boolean, modifier: Modifier) -> Unit,
) {
    val travel = if (LocalReduceMotion.current) 0.dp else (SenkoMotion.RISE / 2).dp
    // A plain fade, which the reduced-motion rule leaves alone.
    val progress = animateFloatAsState(if (confirmed) 1f else 0f, SenkoMotion.tween(SenkoMotion.STANDARD), label = "confirmation")
    Box(contentAlignment = Alignment.Center) {
        val resting = Modifier.graphicsLayer {
            alpha = 1f - progress.value
            translationY = -travel.toPx() * progress.value
        }
        layer(false, !confirmed, if (confirmed) resting.clearAndSetSemantics {} else resting)
        val word = Modifier.graphicsLayer {
            alpha = progress.value
            translationY = travel.toPx() * (1f - progress.value)
        }
        layer(true, confirmed, if (confirmed) word else word.clearAndSetSemantics {})
    }
}
