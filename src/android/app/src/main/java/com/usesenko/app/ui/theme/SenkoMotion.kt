package com.usesenko.app.ui.theme

import android.database.ContentObserver
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import androidx.compose.animation.EnterTransition
import androidx.compose.animation.ExitTransition
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.FiniteAnimationSpec
import androidx.compose.animation.core.InfiniteRepeatableSpec
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.SpringSpec
import androidx.compose.animation.core.TweenSpec
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.spring
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext

/**
 * Shared motion tokens, matching iOS `SenkoMotion` (approved direction: purposeful, eased out, no bounce).
 * Pair every use with [LocalReduceMotion]: reduced motion shows the finished state without movement.
 */
object SenkoMotion {
    /** Taps, toggles and other instant feedback. */
    const val QUICK = 120
    /** Small state changes: selection, show/hide. */
    const val STANDARD = 220
    /** Layout changes: expanding, sliding between places. */
    const val EMPHASIZED = 320
    /** Entrances. */
    const val ENTRANCE = 480
    /** Passing-note visible time, short and long. */
    const val TOAST_SHORT = 1600
    const val TOAST_LONG = 4000
    /** One cycle of a steady loop: a spinner's turn, one step of marching ants. */
    const val LOOP_CYCLE = 900
    /** One way of a pulse that breathes while work goes on. */
    const val LOOP_PULSE = 800
    /** One pass of a sweep or of an illustrated example; the style guide caps illustrated passes at 5.2 seconds. */
    const val LOOP_PASS = 2800

    /** How far a pressed control shrinks. */
    const val PRESS_SCALE = 0.975f
    /** The size an arriving glyph starts from. */
    const val SWAP_SCALE = 0.6f
    /** How far an arriving element travels up to its place, in dp. */
    const val RISE = 8
    /** The gap between items of a staggered entrance (ms); items after the [STAGGER_MAX]th arrive with it. */
    const val STAGGER_STEP = 45
    const val STAGGER_MAX = 6
    /** The fraction of finger travel applied past a drag's end stop. */
    const val DRAG_RESISTANCE = 0.3f

    /** The duration for leaving: one token shorter than arriving. A value that is not a token returns itself. */
    fun exitOf(durationMillis: Int): Int = when (durationMillis) {
        ENTRANCE -> EMPHASIZED
        EMPHASIZED -> STANDARD
        STANDARD -> QUICK
        else -> durationMillis
    }

    /** The shared curve's control points, cubic-bezier(0.25, 1, 0.5, 1). */
    val EaseCurve: List<Float> = listOf(0.25f, 1f, 0.5f, 1f)

    /** Ease-out quart: fast start, gentle settle. */
    val Ease = CubicBezierEasing(EaseCurve[0], EaseCurve[1], EaseCurve[2], EaseCurve[3])

    /**
     * The settle spring's response (seconds) and damping ratio, as iOS `SenkoMotion.settle`: things that come to rest
     * where a finger left them, such as a dragged panel snapping into place.
     */
    const val SETTLE_RESPONSE = 0.35f
    const val SETTLE_DAMPING = 0.86f

    /** Compose stiffness for a spring that takes [response] seconds per period: (2π / response)². */
    fun stiffnessFor(response: Float): Float {
        val omega = 2f * Math.PI.toFloat() / response
        return omega * omega
    }

    /** The settle spring; pair it with [LocalReduceMotion] (or use [settleSpec]). */
    fun <T> settle(): SpringSpec<T> = spring(dampingRatio = SETTLE_DAMPING, stiffness = stiffnessFor(SETTLE_RESPONSE))

    /** [settle], or no animation under reduced motion. */
    fun <T> settleSpec(reduceMotion: Boolean): FiniteAnimationSpec<T> = if (reduceMotion) snap() else settle()

    fun <T> tween(durationMillis: Int, delayMillis: Int = 0): FiniteAnimationSpec<T> =
        androidx.compose.animation.core.tween(durationMillis, delayMillis, Ease)

    /** [tween], or no animation under reduced motion: the value is simply at its target. */
    fun <T> spec(durationMillis: Int, reduceMotion: Boolean, delayMillis: Int = 0): FiniteAnimationSpec<T> =
        if (reduceMotion) snap() else tween(durationMillis, delayMillis)

    fun fadeIn(durationMillis: Int = STANDARD): EnterTransition = androidx.compose.animation.fadeIn(tween(durationMillis))

    fun fadeOut(durationMillis: Int = STANDARD): ExitTransition = androidx.compose.animation.fadeOut(tween(durationMillis))

    /** A fade joined by [movement] (a slide, scale or expand); reduced motion keeps the fade alone. */
    inline fun enter(reduceMotion: Boolean, durationMillis: Int = STANDARD, movement: () -> EnterTransition): EnterTransition =
        if (reduceMotion) fadeIn(durationMillis) else fadeIn(durationMillis) + movement()

    /** A fade joined by [movement]; reduced motion keeps the fade alone. */
    inline fun exit(reduceMotion: Boolean, durationMillis: Int = STANDARD, movement: () -> ExitTransition): ExitTransition =
        if (reduceMotion) fadeOut(durationMillis) else fadeOut(durationMillis) + movement()

    // Loops, for movement that repeats for as long as real work goes on. None of them reads reduced motion: do not
    // start one under LocalReduceMotion, and show the resting state instead.

    /** Steady and one way, over [LOOP_CYCLE]: a spinner's turn. */
    fun cycleLoop(): InfiniteRepeatableSpec<Float> = infiniteRepeatable(linear(LOOP_CYCLE))

    /** There and back on the shared curve, [LOOP_PULSE] each way: a mark that breathes. */
    fun pulseLoop(): InfiniteRepeatableSpec<Float> = infiniteRepeatable(
        androidx.compose.animation.core.tween(LOOP_PULSE, easing = Ease), RepeatMode.Reverse)

    /** Steady and one way, over [LOOP_PASS]: a sweep across a surface. */
    fun passLoop(): InfiniteRepeatableSpec<Float> = infiniteRepeatable(linear(LOOP_PASS))

    /**
     * One of a row of dots that move one after another: [ENTRANCE] each way, waiting [QUICK] for each dot before it
     * at the start of every way.
     */
    fun waveLoop(order: Int): InfiniteRepeatableSpec<Float> = infiniteRepeatable(
        androidx.compose.animation.core.tween(ENTRANCE, delayMillis = order.coerceAtLeast(0) * QUICK, easing = Ease), RepeatMode.Reverse)

    /** One steady pass over [LOOP_PASS] that does not repeat: an illustrated example whose steps ease themselves ([step]). */
    fun pass(): TweenSpec<Float> = linear(LOOP_PASS)

    private fun linear(durationMillis: Int): TweenSpec<Float> =
        androidx.compose.animation.core.tween(durationMillis, easing = LinearEasing)

    /** The eased progress of a step that runs from [start] to [end] within an overall 0…1 [progress]. */
    fun step(progress: Float, start: Float, end: Float): Float {
        val local = ((progress - start) / (end - start).coerceAtLeast(0.0001f)).coerceIn(0f, 1f)
        val rest = 1f - local
        return 1f - rest * rest * rest * rest
    }
}

/**
 * True when the person turned animations off (Settings › Accessibility › Remove animations, or a zero
 * animator duration scale). Every Senko animation reads this, as iOS reads Reduce Motion.
 */
val LocalReduceMotion = compositionLocalOf { false }

/** The spec for `animate*AsState` and `Animatable`: the token's eased tween, or a snap under [LocalReduceMotion]. */
@Composable
fun <T> senkoSpec(durationMillis: Int = SenkoMotion.STANDARD): FiniteAnimationSpec<T> =
    SenkoMotion.spec(durationMillis, LocalReduceMotion.current)

/** The one place Senko reads the system setting; composables use [LocalReduceMotion]. */
fun reduceMotionEnabled(context: android.content.Context): Boolean =
    reducesMotion(Settings.Global.getFloat(context.contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f))

/** A zero animator duration scale is what "Remove animations" sets; any other scale (slow or fast) still animates. */
internal fun reducesMotion(animatorDurationScale: Float): Boolean = animatorDurationScale == 0f

/** Follows the setting while the app runs: turning animations off takes effect without a restart. */
@Composable
internal fun rememberReduceMotion(): Boolean {
    val context = LocalContext.current
    var reduceMotion by remember(context) { mutableStateOf(reduceMotionEnabled(context)) }
    DisposableEffect(context) {
        val resolver = context.contentResolver
        val observer = object : ContentObserver(Handler(Looper.getMainLooper())) {
            override fun onChange(selfChange: Boolean) {
                reduceMotion = reduceMotionEnabled(context)
            }
        }
        resolver.registerContentObserver(Settings.Global.getUriFor(Settings.Global.ANIMATOR_DURATION_SCALE), false, observer)
        // A change between the first read and the registration.
        reduceMotion = reduceMotionEnabled(context)
        onDispose { resolver.unregisterContentObserver(observer) }
    }
    return reduceMotion
}
