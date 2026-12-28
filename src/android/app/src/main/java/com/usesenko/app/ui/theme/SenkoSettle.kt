package com.usesenko.app.ui.theme

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.AnimationVector1D
import kotlin.math.abs

/**
 * The settle pattern, for a drag that is let go: which stop the surface comes to rest at and how it resists past
 * its ends. [senkoSettleTo] takes it there.
 */
object SenkoSettle {
    /** Seconds of release velocity carried forward to find where a flick would land. */
    const val PROJECTION_TIME = 0.2f

    /**
     * The stop nearest to where the release is heading, the lower one on a tie. Without stops the surface stays where
     * it is. [velocity] is in [position] units per second; one that is not finite counts as still.
     */
    fun target(position: Float, velocity: Float, stops: List<Float>): Float {
        val projected = position + (if (velocity.isFinite()) velocity else 0f) * PROJECTION_TIME
        return stops.minWithOrNull(compareBy<Float> { abs(it - projected) }.thenBy { it }) ?: position
    }

    /**
     * Where the surface is drawn for a drag at [position]: past [min] or [max] it follows the finger only in part.
     * The two ends may come in either order.
     */
    fun resisted(position: Float, min: Float, max: Float): Float {
        val end = position.coerceIn(minOf(min, max), maxOf(min, max))
        return end + (position - end) * SenkoMotion.DRAG_RESISTANCE
    }

    /** The place of the finger for a surface drawn at [drawn]: the reverse of [resisted]. */
    fun unresisted(drawn: Float, min: Float, max: Float): Float {
        val end = drawn.coerceIn(minOf(min, max), maxOf(min, max))
        return end + (drawn - end) / SenkoMotion.DRAG_RESISTANCE
    }

    /**
     * The speed the settle starts at: the release [velocity], but toward the target no faster than would cover the
     * [distance] left in [PROJECTION_TIME]. A harder flick would carry the surface past its stop. [distance] is the
     * signed travel left to the target.
     */
    fun startVelocity(velocity: Float, distance: Float): Float {
        if (!velocity.isFinite() || !distance.isFinite()) return 0f
        val limit = abs(distance) / PROJECTION_TIME
        // Toward the target is the sign of the distance left.
        return if (distance >= 0f) minOf(velocity, limit) else maxOf(velocity, -limit)
    }
}

/**
 * Springs to [target], carrying on at the release [velocity] ([SenkoSettle.startVelocity]) when that leads toward it. One
 * that leads away, or a value already at its target, starts still: the speed would carry the surface past its stop.
 * Under reduced motion the value is there at once.
 */
suspend fun Animatable<Float, AnimationVector1D>.senkoSettleTo(target: Float, velocity: Float, reduceMotion: Boolean) {
    if (reduceMotion) {
        snapTo(target)
    } else {
        val distance = target - value
        val start = if (distance * velocity > 0f) SenkoSettle.startVelocity(velocity, distance) else 0f
        animateTo(target, SenkoMotion.settle(), initialVelocity = start)
    }
}
