package com.usesenko.app.ui.sessions

import android.os.Build
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.runtime.withFrameMillis
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.res.colorResource
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.navigation.ShownChat
import com.usesenko.app.ui.sessions.BootAnimation.Piece
import com.usesenko.app.ui.theme.SenkoSpace

/** One launch's animation: armed before the first frame, then played by [BootAnimationHost]. */
@Stable
class BootClock(launch: BootAnimation.Launch) {
    enum class Phase { Idle, Armed, Playing, Done }

    var phase by mutableStateOf(Phase.Idle)
        private set
    var timeMs by mutableIntStateOf(0)
        private set
    /** The header mark's bounds in the root, reported by [bootMarkTarget]. */
    var markTarget by mutableStateOf<Rect?>(null)

    init {
        if (!BootAnimation.playedThisProcess && BootAnimation.shouldPlay(launch)) {
            BootAnimation.playedThisProcess = true
            phase = Phase.Armed
        }
    }

    /** The launch pose is up or the pieces are moving. */
    val isActive: Boolean get() = phase == Phase.Armed || phase == Phase.Playing

    fun play() {
        if (phase == Phase.Armed) phase = Phase.Playing
    }

    /** Moves the playing animation to [timeMs]; at the end it is done. */
    fun advance(timeMs: Int) {
        if (phase != Phase.Playing) return
        if (timeMs >= BootAnimation.TOTAL_MS) finish() else this.timeMs = timeMs
    }

    /** Everything jumps to its finished place. */
    fun finish() {
        phase = Phase.Done
    }

    fun progress(piece: Piece, index: Int = 0): Float = when (phase) {
        Phase.Idle, Phase.Done -> 1f
        Phase.Armed -> 0f
        Phase.Playing -> BootAnimation.progress(piece, index, timeMs)
    }

    val dockProgress: Float get() = when (phase) {
        Phase.Idle, Phase.Done -> 1f
        Phase.Armed -> 0f
        Phase.Playing -> BootAnimation.dockProgress(timeMs)
    }
}

/** This activity's launch animation; null outside a launching activity, where everything shows finished. */
val LocalBootClock = staticCompositionLocalOf<BootClock?> { null }

private const val REQUEST_ENTRY_START_SCALE = 0.6f

/** Fades in and rises on the piece's turn in the launch animation. The request entry also grows from the centre. */
fun Modifier.bootReveal(piece: Piece, index: Int = 0): Modifier = composed {
    val clock = LocalBootClock.current ?: return@composed this
    graphicsLayer {
        val progress = clock.progress(piece, index)
        // Not an offscreen layer: that would clip what a piece draws outside its bounds (the peeking mascot).
        compositingStrategy = CompositingStrategy.ModulateAlpha
        alpha = progress
        translationY = (1f - progress) * SenkoSpace.s12.toPx()
        if (piece == Piece.RequestEntry) {
            val scale = REQUEST_ENTRY_START_SCALE + (1f - REQUEST_ENTRY_START_SCALE) * progress
            scaleX = scale
            scaleY = scale
        }
    }
}

/** Marks the header mark the launch screen's mark lands on. It stays hidden until the flying copy arrives. */
fun Modifier.bootMarkTarget(): Modifier = composed {
    val clock = LocalBootClock.current ?: return@composed this
    onGloballyPositioned { if (clock.isActive) clock.markTarget = it.boundsInRoot() }
        .graphicsLayer { alpha = if (clock.isActive) 0f else 1f }
}

/**
 * Owns the activity's launch animation: provides the clock, redraws the launch screen over [content] (its paper
 * fades away as its mark flies to the header), and lets any touch through to Home while ending the animation.
 */
@Composable
fun BootAnimationHost(launch: BootAnimation.Launch, onScreen: Boolean, content: @Composable () -> Unit) {
    val clock = remember { BootClock(launch) }
    val shownChat by ShownChat.id.collectAsState()
    LaunchedEffect(shownChat) { if (shownChat != null) clock.finish() }
    // The animation waits for the system launch screen to go, or it would play underneath it. A launch that shows
    // no launch screen never reports that, so past the longest wait it plays anyway.
    var waitedLongEnough by remember { mutableStateOf(false) }
    LaunchedEffect(clock) {
        kotlinx.coroutines.delay(BootAnimation.LONGEST_WAIT_MS.toLong())
        waitedLongEnough = true
    }
    val ready = onScreen || waitedLongEnough
    LaunchedEffect(clock, ready) {
        if (!clock.isActive || !ready) return@LaunchedEffect
        clock.play()
        val start = withFrameMillis { it }
        while (clock.phase == BootClock.Phase.Playing) {
            clock.advance(withFrameMillis { (it - start).toInt() })
        }
    }
    Box(Modifier.fillMaxSize().pointerInput(clock) {
        awaitEachGesture {
            awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
            clock.finish()
        }
    }) {
        CompositionLocalProvider(LocalBootClock provides clock, content = content)
        if (clock.isActive) LaunchScreenOverlay(clock)
    }
}

/** The launch image's side: the system splash screen's icon from Android 12, the launch layer's box before. */
private val launchImageSide get() = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) 288.dp else 240.dp // style: exception (Brand marks and mascot: matches the system launch screen's image, which is not a token)

@Composable
private fun LaunchScreenOverlay(clock: BootClock) {
    val paper = colorResource(R.color.senko_launch_background)
    val mark = painterResource(R.drawable.senko_launch_mark)
    // The overlay fills the edge-to-edge root, so its centre is the window's.
    Canvas(Modifier.fillMaxSize().clearAndSetSemantics { }) {
        val progress = clock.dockProgress
        drawRect(paper, alpha = 1f - progress)
        val target = clock.markTarget
        val launchSide = launchImageSide.toPx()
        val side = if (target == null) launchSide else BootAnimation.flightSide(launchSide, target.width, progress)
        val centre = if (target == null) center else Offset(
            BootAnimation.flightCentre(center.x, target.center.x, progress),
            BootAnimation.flightCentre(center.y, target.center.y, progress))
        translate(centre.x - side / 2f, centre.y - side / 2f) {
            // With nowhere to land, the mark fades out where it is.
            with(mark) { draw(Size(side, side), alpha = if (target == null) 1f - progress else 1f) }
        }
    }
}
