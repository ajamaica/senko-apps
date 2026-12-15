package com.usesenko.app.ui.chat.engine

import com.usesenko.app.ui.chat.ChatViewModel
import com.usesenko.app.ui.chat.ChatVmHarness
import java.util.Collections
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineExceptionHandler
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain

/**
 * Main thread and view model scope for the chat engine contract tests.
 *
 * Main is a single-thread executor. Each view model built by [ChatVmHarness]
 * gets its own viewModelScope (see [installScope]) whose handler records
 * unhandled exceptions in [uncaught] instead of letting them reach the
 * thread's handler, where kotlinx-coroutines-test would report them in a later
 * test. Each test class checks [uncaught] in its teardown.
 */
@OptIn(ExperimentalCoroutinesApi::class)
internal class ChatVmTestMain {
    private val executor = Executors.newSingleThreadExecutor { Thread(it, "test-main") }
    private val dispatcher = executor.asCoroutineDispatcher()

    /** Exceptions that left a view model coroutine unhandled during this test. */
    val uncaught: MutableList<Throwable> = Collections.synchronizedList(mutableListOf())

    fun start() {
        Dispatchers.setMain(dispatcher)
    }

    /** Lets queued Main work finish, then restores Main. Returns what was left unhandled. */
    fun finish(): List<Throwable> {
        try {
            flush()
            return synchronized(uncaught) { uncaught.toList() }
        } finally {
            Dispatchers.resetMain()
            dispatcher.close()
        }
    }

    /**
     * Gives [vm] one viewModelScope, as a constructed view model has. [dispatcher]
     * is Main by default; a test dispatcher lets a test drive delays in virtual time.
     */
    fun installScope(vm: ChatViewModel, dispatcher: CoroutineDispatcher = Dispatchers.Main.immediate) {
        val scope = CoroutineScope(
            SupervisorJob() + dispatcher + CoroutineExceptionHandler { _, e -> uncaught += e },
        )
        val impl = Class.forName("androidx.lifecycle.viewmodel.internal.ViewModelImpl")
            .getConstructor(CoroutineScope::class.java)
            .newInstance(scope)
        ChatVmHarness.set(vm, "impl", impl)
    }

    /** Waits until everything already queued on Main has run. */
    fun flush() {
        executor.submit {}.get(5, TimeUnit.SECONDS)
    }

    /** Runs [block] with Main blocked, so work it posts to Main waits until the block returns. */
    fun <T> whilePaused(block: () -> T): T {
        val gate = CountDownLatch(1)
        val parked = CountDownLatch(1)
        executor.submit { parked.countDown(); gate.await(5, TimeUnit.SECONDS) }
        parked.await(5, TimeUnit.SECONDS)
        try { return block() } finally { gate.countDown() }
    }

    /** Runs [block] on Main and returns its result. */
    fun <T> onMain(block: () -> T): T = executor.submit(block).get(5, TimeUnit.SECONDS)
}
