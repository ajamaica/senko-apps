package com.usesenko.app.decks

import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/** DeckModel's Ask Senko owner token: only the holder steps under the hold or lets it go. */
class AskHoldTest {
    @Test fun onlyTheOwnerStepsAndReleases() {
        val lock = AskHold()
        val old = Any()
        val newer = Any()
        assertTrue(lock.take(old))
        assertFalse("one holder at a time", lock.take(newer))
        assertTrue(lock.release(old))
        assertTrue(lock.take(newer))
        assertFalse("a late release by the old owner does nothing", lock.release(old))
        assertSame(newer, lock.holder)
        assertTrue("the old owner's step is refused", runCatching { lock.checkStep(old) }.isFailure)
        lock.checkStep(newer)
        assertTrue(lock.release(newer))
        assertNull(lock.holder)
        assertTrue("nobody holds: every step is refused", runCatching { lock.checkStep(newer) }.isFailure)
        assertFalse(lock.release(newer))
    }
}
