package com.usesenko.app.code.ui

import android.util.Log
import androidx.annotation.MainThread
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/**
 * Another project's chat row while a project is open (CodeActivity.onNewIntent): the open workspace closes first
 * ([close], a close nobody answered, so unsaved edits are kept), then [request]'s `open` runs once with the target.
 *
 * The guard is set synchronously on the main thread when the first request comes. Later requests while the switch runs
 * start nothing; the newest target replaces the pending one (the last row tapped is the one that opens). A close that
 * throws still opens the target; one still running after [waitMillis] is no longer waited for (it goes on in [scope],
 * and the other project's workspace never waits on it: different projects), so a tap is never swallowed. Plain JVM
 * code, tested on the JVM.
 */
@MainThread
class CodeProjectSwitch<T>(
    private val scope: CoroutineScope,
    private val close: suspend () -> Unit,
    private val waitMillis: Long = WAIT_MILLIS,
) {
    private var target: T? = null
    private var open: ((T) -> Unit)? = null

    /** A switch is running. */
    var inProgress = false
        private set

    /** Starts a switch to [next], or retargets the running one. True when this call started it. */
    fun request(next: T, open: (T) -> Unit): Boolean {
        target = next
        this.open = open
        if (inProgress) return false
        inProgress = true
        scope.launch {
            val closing = scope.launch {
                runCatching { close() }.onFailure { Log.w(TAG, "close before switching failed: ${it.javaClass.simpleName}") }
            }
            if (withTimeoutOrNull(waitMillis) { closing.join() } == null) Log.w(TAG, "close before switching still running")
            val chosen = target
            val run = this@CodeProjectSwitch.open
            target = null
            this@CodeProjectSwitch.open = null
            inProgress = false
            if (chosen != null && run != null) run(chosen)
        }
        return true
    }

    companion object {
        private const val TAG = "CodeSwitch"
        /** How long the switch waits for the close (saves and recovery copies) before it opens the other project anyway. */
        const val WAIT_MILLIS = 10_000L
    }
}
