package com.usesenko.app.ui.components

import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.pointer.PointerEvent
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.PointerId
import androidx.compose.ui.input.pointer.PointerInputChange
import androidx.compose.ui.input.pointer.PointerInputScope
import androidx.compose.ui.input.pointer.changedToUpIgnoreConsumed
import androidx.compose.ui.input.pointer.positionChangeIgnoreConsumed
import androidx.compose.ui.input.pointer.util.VelocityTracker
import androidx.compose.ui.unit.Velocity
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch

/**
 * The drags of a surface that moves under the finger and settles when it is let go: [onDrag] gets the finger's moves and
 * [onRelease] its speed, both physical. A drag that is cancelled, or cut off because the pointer input starts again,
 * ends in [onCancel].
 */
internal suspend fun PointerInputScope.detectSettleDrags(
    orientation: Orientation,
    onStart: () -> Unit = {},
    onCancel: () -> Unit,
    onRelease: (velocity: Float) -> Unit,
    onDrag: (delta: Float) -> Unit,
) = coroutineScope {
    val travel = FingerTravel(orientation)
    // Beside the gesture, and before it sees each event: it reports neither the touch, nor the moves before it is a drag,
    // nor when the finger lifts.
    launch(start = CoroutineStart.UNDISPATCHED) {
        awaitPointerEventScope { while (true) travel.add(awaitPointerEvent(PointerEventPass.Initial)) }
    }
    var held = false
    val start = { _: Offset -> held = true; onStart() }
    val drag = { change: PointerInputChange, delta: Float -> change.consume(); onDrag(delta) }
    val release = { held = false; onRelease(travel.speed(viewConfiguration.maximumFlingVelocity)) }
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

/**
 * How far the finger has gone since it touched, and how fast, by the rules of the platform's own tracking. The pointer's
 * position can't be tracked as it is: it moves with the surface, and `Modifier.draggable` adds what the surface settled
 * by since the last drag, which can turn the speed of the next one round.
 */
private class FingerTravel(private val orientation: Orientation) {
    private val tracker = VelocityTracker()
    private var finger: PointerId? = null
    private var travel = 0f
    private var movedAt = 0L

    fun add(event: PointerEvent) {
        if (event.changes.none { it.previousPressed }) {
            val down = event.changes.firstOrNull { it.pressed } ?: return
            finger = down.id
            travel = 0f
            tracker.resetTracking()
            track(down.uptimeMillis, travel)
            return
        }
        val change = event.changes.firstOrNull { it.id == finger } ?: return
        if (change.changedToUpIgnoreConsumed()) {
            // The drag goes on with a finger that is still down.
            event.changes.firstOrNull { it.pressed }?.let { finger = it.id }
            if (change.uptimeMillis - movedAt > STOPPED_MILLIS) tracker.resetTracking()
            return
        }
        for (earlier in change.historical) track(earlier.uptimeMillis, travel + along(earlier.position - change.previousPosition))
        travel += along(change.positionChangeIgnoreConsumed())
        track(change.uptimeMillis, travel)
    }

    fun speed(maximum: Float): Float = tracker.calculateVelocity(Velocity(maximum, maximum)).x

    private fun track(uptimeMillis: Long, at: Float) {
        tracker.addPosition(uptimeMillis, Offset(at, 0f))
        movedAt = uptimeMillis
    }

    private fun along(offset: Offset): Float = if (orientation == Orientation.Horizontal) offset.x else offset.y

    private companion object {
        /** A finger that lifts later than this after its last move had stopped: Compose's own (private) limit for a pointer. */
        const val STOPPED_MILLIS = 40L
    }
}
