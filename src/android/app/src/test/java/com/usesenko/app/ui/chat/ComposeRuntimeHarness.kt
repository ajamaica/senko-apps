package com.usesenko.app.ui.chat

import androidx.compose.runtime.AbstractApplier
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Composition
import androidx.compose.runtime.MonotonicFrameClock
import androidx.compose.runtime.Recomposer
import androidx.compose.runtime.snapshots.Snapshot
import kotlin.coroutines.Continuation
import kotlin.coroutines.resume
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withContext

/** A frame clock the test steps by hand; [waiting] is how many callers want the next frame. */
internal class ManualFrameClock : MonotonicFrameClock {
    private class Waiter<R>(val onFrame: (Long) -> R, val continuation: Continuation<R>) {
        fun run(nanos: Long) = continuation.resume(onFrame(nanos))
    }

    private var waiters = ArrayList<Waiter<*>>()
    val waiting: Int get() = waiters.size

    override suspend fun <R> withFrameNanos(onFrame: (Long) -> R): R = suspendCancellableCoroutine { continuation ->
        val waiter = Waiter(onFrame, continuation)
        waiters.add(waiter)
        continuation.invokeOnCancellation { waiters.remove(waiter) }
    }

    fun frame(nanos: Long) {
        val due = waiters
        waiters = ArrayList()
        due.forEach { it.run(nanos) }
    }
}

/**
 * A real composition with no UI behind it, on the test scheduler, so effects can be exercised for what
 * they restart and when they publish. Android's main loop plays no part.
 */
@OptIn(ExperimentalCoroutinesApi::class)
internal class ComposeRuntimeHarness(private val scope: TestScope, val clock: ManualFrameClock) {
    /** The time of the last frame delivered through [frame]. */
    var frameNanos = 0L
        private set

    /** Lets snapshot writes, effects and any recomposition they cause run to rest, without moving time. */
    fun settle() {
        repeat(SETTLE_ROUNDS) {
            Snapshot.sendApplyNotifications()
            scope.runCurrent()
        }
    }

    /** Delivers one frame at [nanos] and settles. */
    fun frame(nanos: Long) {
        frameNanos = nanos
        clock.frame(nanos)
        settle()
    }

    /**
     * Delivers frames until nothing wants one, because an effect's write only recomposes on the frame
     * after the one that started it. Bounded for a driver that keeps asking.
     */
    fun recompose() {
        settle()
        repeat(MAX_FRAMES) {
            if (clock.waiting == 0) return
            frame(frameNanos + 1)
        }
    }

    fun advance(millis: Long) {
        scope.advanceTimeBy(millis)
        scope.runCurrent()
        settle()
    }

    private companion object {
        const val SETTLE_ROUNDS = 4
        const val MAX_FRAMES = 6
    }
}

private object NoNodes : AbstractApplier<Unit>(Unit) {
    override fun insertTopDown(index: Int, instance: Unit) = Unit
    override fun insertBottomUp(index: Int, instance: Unit) = Unit
    override fun remove(index: Int, count: Int) = Unit
    override fun move(from: Int, to: Int, count: Int) = Unit
    override fun onClear() = Unit
}

/** Runs [test] against a composition of [content]. */
@OptIn(ExperimentalCoroutinesApi::class)
internal fun composing(content: @Composable () -> Unit, test: ComposeRuntimeHarness.() -> Unit) = runTest {
    val clock = ManualFrameClock()
    withContext(clock) {
        val recomposer = Recomposer(coroutineContext)
        val running = launch { recomposer.runRecomposeAndApplyChanges() }
        val composition = Composition(NoNodes, recomposer)
        composition.setContent(content)
        val harness = ComposeRuntimeHarness(this@runTest, clock)
        harness.recompose()
        harness.test()
        composition.dispose()
        recomposer.cancel()
        running.cancel()
    }
}
