package com.usesenko.app.ui.components

import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.pointer.PointerInputChange
import androidx.compose.ui.input.pointer.PointerInputScope
import androidx.compose.ui.input.pointer.util.VelocityTracker

/**
 * The drags of a surface that moves under the finger and settles when it is let go: [onDrag] gets the finger's moves and
 * [onRelease] its speed, both physical. A drag that is cancelled, or cut off because the pointer input starts again,
 * ends in [onCancel].
 *
 * The speed is the finger's own travel over time. The pointer's position moves with the surface, and `Modifier.draggable`
 * adds what the surface settled by since the last drag, which can turn the speed of the next one round.
 */
internal suspend fun PointerInputScope.detectSettleDrags(
    orientation: Orientation,
    onStart: () -> Unit = {},
    onCancel: () -> Unit,
    onRelease: (velocity: Float) -> Unit,
    onDrag: (delta: Float) -> Unit,
) {
    val tracker = VelocityTracker()
    var travel = 0f
    var held = false
    val start = { _: Offset ->
        held = true
        travel = 0f
        tracker.resetTracking()
        onStart()
    }
    val drag = { change: PointerInputChange, delta: Float ->
        change.consume()
        travel += delta
        tracker.addPosition(change.uptimeMillis, Offset(travel, 0f))
        onDrag(delta)
    }
    val release = { held = false; onRelease(tracker.calculateVelocity().x) }
    val cancel = { held = false; onCancel() }
    try {
        when (orientation) {
            Orientation.Horizontal -> detectHorizontalDragGestures(start, release, cancel, drag)
            Orientation.Vertical -> detectVerticalDragGestures(start, release, cancel, drag)
        }
    } finally {
        if (held) onCancel()
    }
}
