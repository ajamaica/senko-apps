package com.usesenko.app.code.core

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * Saves a while after the last change: [touched] after every command restarts the wait, and [flush] saves at once when
 * something is pending (ON_STOP, tab close, project close, before a project search). One save runs at a time; a change
 * made while a save runs is saved by the next one. Saves run on [scope] (the workspace's, on the main thread); used from
 * that thread only. iOS twin: Code/Core/CodeAutosave.swift.
 */
class CodeAutosave(
    private val scope: CoroutineScope,
    private val delayMillis: Long = 2_000,
    private val save: suspend () -> Unit,
) {
    private var timer: Job? = null
    private var pending = false
    private var running: Deferred<Result<Unit>>? = null

    /** The last timed save's failure (a flush throws its own). */
    var lastError: Throwable? = null
        private set

    val hasPending: Boolean get() = pending

    /** A change was made: save [delayMillis] after the last one. The wait starts now, not when the timer runs. */
    fun touched() {
        pending = true
        timer?.cancel()
        timer = scope.launch(start = CoroutineStart.UNDISPATCHED) {
            delay(delayMillis)
            // The timer's own flush must not cancel itself.
            if (timer === coroutineContext[Job]) timer = null
            try {
                flush()
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (failure: Throwable) {
                lastError = failure
            }
        }
    }

    /**
     * Saves now if anything is pending (or, with [force], in any case: Ctrl+S, Try again), after any save already
     * running; a failed save stays pending and is thrown.
     */
    suspend fun flush(force: Boolean = false) {
        if (force) pending = true
        timer?.cancel()
        timer = null
        // Several flushes can wait on one save: each waits until no save runs, so a newer save is never overlapped.
        while (true) {
            val current = running ?: break
            current.join()
            if (running === current) running = null
        }
        if (!pending) return
        pending = false
        // The save's outcome is a value, so a failure never cancels [scope]; the task clears itself when it ends, also
        // when this caller is cancelled while it runs (the next flush still waits for it), and a failure marks the work
        // pending again from inside the task, so a cancelled caller can't lose it.
        val task = scope.async { runCatching { save() }.onFailure { pending = true } }
        running = task
        task.invokeOnCompletion { if (running === task) running = null }
        task.await().onFailure { failure -> throw failure }
        lastError = null
    }

    /** Drops anything pending without saving (a reload threw the edits away). */
    fun cancel() {
        timer?.cancel()
        timer = null
        pending = false
    }
}
