package com.usesenko.app.ui.preview

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Whether the WebView has profiles is asked once per process and shared by every caller. Only a definite "no" takes
 * the no-profile fallback; a check that fails is unknown, and an unknown answer blocks (no page in the default profile).
 */
class ProfileSupportTest {
    @Test fun anErrorIsUnknownNotUnsupported() {
        assertEquals(ProfileSupport.SUPPORTED, ProfileSupport.evaluate { true })
        assertEquals(ProfileSupport.UNSUPPORTED, ProfileSupport.evaluate { false })
        assertEquals(ProfileSupport.UNKNOWN, ProfileSupport.evaluate { throw IllegalStateException("made-up provider failure") })
        // Only a definite no takes the fallback; unknown goes the profile way, where no profile means blocked.
        assertFalse(ProfileSupport.UNKNOWN.takesFallback)
        assertTrue(ProfileSupport.UNSUPPORTED.takesFallback)
        assertFalse(ProfileSupport.UNKNOWN.usable)
        assertTrue(ProfileSupport.SUPPORTED.usable)
    }

    @Test fun aDefiniteAnswerIsKeptAndAFailedCheckIsAskedAgain() {
        var asked = 0
        var now = 0L
        var fail = true
        val once = ProfileSupport.Once(clock = { now }) { asked++; if (fail) throw IllegalStateException("made-up") else true }
        assertEquals(ProfileSupport.UNKNOWN, once.get())
        // Within the back-off it is not asked again.
        now = 1_000
        assertEquals(ProfileSupport.UNKNOWN, once.get())
        assertEquals(1, asked)
        // After it, the provider has come back: asked again, and the definite answer is kept.
        fail = false
        now = 1_000 + ProfileSupport.RETRY_MS
        assertEquals(ProfileSupport.SUPPORTED, once.get())
        now += 60_000
        assertEquals(ProfileSupport.SUPPORTED, once.get())
        assertEquals(2, asked)
    }
}
