package com.usesenko.app.crash

import org.junit.Assert.assertEquals
import org.junit.Test

/** A safe-mode listener can be removed, so a chat that is gone is not kept by the detector. */
class CrashSafeModeListenersTest {
    @Test fun aRemovedListenerIsNoLongerHeld() {
        val before = CrashFrequencyDetector.listenerCount()
        val removeFirst = CrashFrequencyDetector.registerSafeModeClearedListener {}
        val removeSecond = CrashFrequencyDetector.registerSafeModeClearedListener {}
        assertEquals(before + 2, CrashFrequencyDetector.listenerCount())
        removeFirst()
        removeFirst()
        assertEquals(before + 1, CrashFrequencyDetector.listenerCount())
        removeSecond()
        assertEquals(before, CrashFrequencyDetector.listenerCount())
    }
}
