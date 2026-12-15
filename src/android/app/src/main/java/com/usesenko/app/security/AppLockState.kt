package com.usesenko.app.security

/**
 * The app lock's verdicts, matching iOS `SessionLockStore`. Unlocks live only in memory, so a
 * relaunch starts locked. [now] must not jump: a clock the user can set would undo the timeout.
 */
internal class AppLockState(
    private val enabled: () -> Boolean,
    private val idleSeconds: () -> Int,
    private val now: () -> Long,
) {
    var isLocked: Boolean = enabled()
        private set

    /** A foreground return (or launch) whose verdict hasn't been taken yet. */
    var needsEvaluation = true
        private set

    private var unlockedAt: Long? = null
    private var backgroundedAt: Long? = null

    fun noteUnlock() {
        unlockedAt = now()
        backgroundedAt = null
        needsEvaluation = false
        isLocked = false
    }

    /** The app left the foreground: remember when, for "Lock on exit", and decide on the way back. */
    fun noteBackgrounded() {
        if (idleSeconds() == LOCK_ON_EXIT) backgroundedAt = now()
        needsEvaluation = true
    }

    /** The lock as an entry point should see it. Only the foreground consumes a background spell. */
    fun refreshed(foreground: Boolean): Boolean {
        if (foreground) {
            if (needsEvaluation) {
                needsEvaluation = false
                isLocked = verdict(consume = true)
            }
            return isLocked
        }
        return isLockDue
    }

    /** Whether the app is locked, or would lock at the pending evaluation. No side effects. */
    val isLockDue: Boolean get() = isLocked || (needsEvaluation && verdict(consume = false))

    /** The setting was turned off, so nothing stays locked. */
    fun noteDisabled() {
        isLocked = false
    }

    private fun verdict(consume: Boolean): Boolean {
        if (!enabled()) return false
        val unlocked = unlockedAt ?: return true
        val idle = idleSeconds()
        return when {
            idle == NEVER -> false
            idle == LOCK_ON_EXIT -> {
                val away = backgroundedAt ?: return false
                val relock = now() - away >= LOCK_ON_EXIT_GRACE_MS
                if (consume) {
                    backgroundedAt = null
                    if (relock) unlockedAt = null
                }
                relock
            }
            else -> {
                val relock = now() - unlocked >= idle * 1000L
                if (consume && relock) unlockedAt = null
                relock
            }
        }
    }

    companion object {
        const val LOCK_ON_EXIT = -1
        const val NEVER = 0

        /** With "Lock on exit", a shorter absence stays unlocked (a share sheet, a quick app switch). */
        const val LOCK_ON_EXIT_GRACE_MS = 15_000L
    }
}
