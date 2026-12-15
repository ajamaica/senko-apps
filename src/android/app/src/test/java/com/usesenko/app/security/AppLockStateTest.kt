package com.usesenko.app.security

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AppLockStateTest {
    private var enabled = true
    private var idle = AppLockState.LOCK_ON_EXIT
    private var clock = 0L
    private fun state() = AppLockState({ enabled }, { idle }, { clock })
    private fun unlocked() = state().apply { noteUnlock() }

    @Test fun aColdLaunchStartsLockedOnlyWhenEnabled() {
        assertTrue(state().refreshed(foreground = true))
        enabled = false
        assertFalse(state().refreshed(foreground = true))
    }

    @Test fun lockOnExitKeepsABriefAbsenceUnlocked() {
        val lock = unlocked()
        lock.noteBackgrounded()
        clock += AppLockState.LOCK_ON_EXIT_GRACE_MS - 1
        assertFalse(lock.refreshed(foreground = true))
    }

    @Test fun lockOnExitLocksAfterTheGrace() {
        val lock = unlocked()
        lock.noteBackgrounded()
        clock += AppLockState.LOCK_ON_EXIT_GRACE_MS
        assertTrue(lock.refreshed(foreground = true))
    }

    @Test fun anIdleWindowCountsFromTheUnlock() {
        idle = 300
        val lock = unlocked()
        clock += 299_000
        lock.noteBackgrounded()
        assertFalse(lock.refreshed(foreground = true))
        clock += 1_000
        lock.noteBackgrounded()
        assertTrue(lock.refreshed(foreground = true))
    }

    @Test fun neverStaysUnlockedUntilRelaunch() {
        idle = AppLockState.NEVER
        val lock = unlocked()
        clock += 86_400_000
        lock.noteBackgrounded()
        assertFalse(lock.refreshed(foreground = true))
        assertTrue(state().refreshed(foreground = true))
    }

    @Test fun onlyTheForegroundConsumesABackgroundSpell() {
        val lock = unlocked()
        lock.noteBackgrounded()
        clock += AppLockState.LOCK_ON_EXIT_GRACE_MS
        assertTrue(lock.refreshed(foreground = false))
        assertTrue(lock.isLockDue)
        assertFalse(lock.isLocked)
        assertTrue(lock.refreshed(foreground = true))
        assertTrue(lock.isLocked)
    }

    @Test fun anEvaluatedForegroundStaysDecided() {
        val lock = unlocked()
        lock.noteBackgrounded()
        assertFalse(lock.refreshed(foreground = true))
        clock += AppLockState.LOCK_ON_EXIT_GRACE_MS * 2
        assertFalse(lock.refreshed(foreground = true))
    }

    @Test fun anUnlockClearsTheLockAndDisablingKeepsItClear() {
        val lock = state()
        assertTrue(lock.refreshed(foreground = true))
        lock.noteUnlock()
        assertFalse(lock.isLocked)

        val other = state()
        other.refreshed(foreground = true)
        enabled = false
        other.noteDisabled()
        assertFalse(other.isLockDue)
    }

}
