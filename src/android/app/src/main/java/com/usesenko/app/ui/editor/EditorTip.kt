package com.usesenko.app.ui.editor

import androidx.compose.foundation.MutatePriority
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.PlainTooltip
import androidx.compose.material3.Text
import androidx.compose.material3.TooltipBox
import androidx.compose.material3.TooltipDefaults
import androidx.compose.material3.rememberTooltipState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.PointerEventTimeoutCancellationException
import androidx.compose.ui.input.pointer.PointerEventType
import androidx.compose.ui.input.pointer.PointerType
import androidx.compose.ui.input.pointer.isOutOfBounds
import androidx.compose.ui.input.pointer.pointerInput
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeout

/**
 * A plain tooltip with [label] over [content], shown on a long press or a pointer's hover. TooltipBox's own input stays
 * off: it wraps the control in a long-click node of its own with no name, which TalkBack's audit flags beside the
 * control's (Slides S4 Task 9; lifted from SlidesTip). The control takes the tip's gestures itself ([content]'s modifier), as TooltipBox would: a
 * hover shows the tip and leaving hides it, and a long press (a timeout, as Material's detector has it: a drag or a
 * release first is no hold) shows it and is not a tap.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun EditorTip(label: String, content: @Composable (tip: Modifier) -> Unit) {
    val state = rememberTooltipState()
    val scope = rememberCoroutineScope()
    val gestures = Modifier
        .pointerInput(state) {
            awaitPointerEventScope {
                while (true) {
                    val event = awaitPointerEvent()
                    if (event.type == PointerEventType.Enter) scope.launch { state.show(MutatePriority.UserInput) }
                    else if (event.type == PointerEventType.Exit) state.dismiss()
                }
            }
        }
        .pointerInput(state) {
            awaitEachGesture {
                val pass = PointerEventPass.Initial
                val down = awaitFirstDown(requireUnconsumed = false, pass = pass)
                if (down.type == PointerType.Mouse) return@awaitEachGesture
                // Only a real, stationary hold shows the tip: a release, a pointer another handler took, or a drag past
                // the touch slop or out of the button (a scroll of the keyboard bar) ends the wait without it.
                val held = try {
                    withTimeout(viewConfiguration.longPressTimeoutMillis) {
                        while (true) {
                            val change = awaitPointerEvent(pass).changes.firstOrNull { it.id == down.id } ?: break
                            if (!change.pressed || change.isConsumed || change.isOutOfBounds(size, extendedTouchPadding)) break
                            if ((change.position - down.position).getDistance() > viewConfiguration.touchSlop) break
                        }
                    }
                    false
                } catch (_: PointerEventTimeoutCancellationException) {
                    true
                }
                if (held) {
                    scope.launch { state.show(MutatePriority.UserInput) }
                    // The press was the tip's: its release is not a tap on the control.
                    do {
                        val event = awaitPointerEvent(pass)
                        event.changes.forEach { it.consume() }
                    } while (event.changes.any { it.pressed })
                }
            }
        }
    TooltipBox(TooltipDefaults.rememberPlainTooltipPositionProvider(), tooltip = { PlainTooltip { Text(label) } },
        state = state, enableUserInput = false) { content(gestures) }
}

