package com.usesenko.app.main

/**
 * Decides whether coming back to the app should open a new chat, for the "new chat" launch
 * preference. Coming back from something the chat itself opened, such as a photo picker, does
 * not count, and `onStart` cannot see that: results arrive between it and `onResume`.
 *
 * Returns with no result still count, so a custom tab or a settings page opens a new chat too.
 */
internal class NewChatReturnRule {
    private var startedBefore = false
    private var behindLock = false
    private var armed = false
    private var held = false

    fun onStarted() {
        // A cold start is AppNavigation's job, and unlocking is not a return.
        if (startedBefore && !behindLock) armed = true
        startedBefore = true
        behindLock = false
    }

    fun onStopped(lockInFront: Boolean) {
        behindLock = lockInFront
    }

    /** An activity result or a deep link owns this return. Either may land before [onStarted]. */
    fun hold() {
        held = true
    }

    /** True once per counted return. */
    fun onResumed(): Boolean = (armed && !held).also {
        armed = false
        held = false
    }
}
