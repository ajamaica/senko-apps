package com.usesenko.app.testing

import java.util.concurrent.Executors
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.InternalCoroutinesApi
import kotlinx.coroutines.MainCoroutineDispatcher
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.internal.MainDispatcherFactory

/**
 * Unit tests run on the JVM, where Android's main looper doesn't exist. Tests set their own Main with
 * `Dispatchers.setMain` and restore it with `resetMain`. Before this factory, a coroutine that went back to
 * Main after that restore (work a view model started and the test didn't wait for) failed with "The main
 * looper is not available". kotlinx-coroutines-test then reported that failure in whichever coroutine test
 * ran next, an unrelated one.
 *
 * This factory ranks above Android's and below kotlinx-coroutines-test's, so `resetMain` now restores this
 * stand-in thread. Late work finishes there instead.
 */
@OptIn(InternalCoroutinesApi::class, ExperimentalCoroutinesApi::class)
class StandInMainDispatcherFactory : MainDispatcherFactory {
    override val loadPriority: Int = Int.MAX_VALUE - 1

    override fun createDispatcher(allFactories: List<MainDispatcherFactory>): MainCoroutineDispatcher =
        StandInMain

    override fun hintOnError(): String? = null

    private object StandInMain : MainCoroutineDispatcher() {
        private val thread = Executors.newSingleThreadExecutor { Thread(it, "stand-in-main").apply { isDaemon = true } }
            .asCoroutineDispatcher()

        override val immediate: MainCoroutineDispatcher get() = this

        override fun isDispatchNeeded(context: kotlin.coroutines.CoroutineContext): Boolean = true

        override fun dispatch(context: kotlin.coroutines.CoroutineContext, block: Runnable) =
            thread.dispatch(context, block)

        override fun toString(): String = "Dispatchers.Main (stand-in)"
    }
}
