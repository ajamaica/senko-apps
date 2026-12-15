package com.usesenko.app.ui.chat.core

/**
 * Tells the session-list PAUSED badge whether a `canResume = true` emission
 * is a NEW interruption (re-stamp the badge's time) or a reload merely
 * re-detecting an old one (keep the original time, so a days-old pause can
 * still age out of the group card's 24h window).
 *
 * The detecting site raises a mark BEFORE it sets `canResume`; the badge
 * collector, which runs later on its own coroutine, consumes the mark when it
 * observes the emission. A generation counter (not a boolean cleared right
 * after the assignment) keeps the mark alive until the collector sees it.
 * A live interruption cancels any unconsumed mark first, so a leftover can
 * never suppress a genuine re-stamp.
 */
internal class PauseBadgeStamp {
    @Volatile private var raised: Long = 0L
    @Volatile private var consumed: Long = 0L

    /** A reload found an already-interrupted tail (iOS `isRedetectingInterruptedTail`). */
    fun markRedetection() {
        raised += 1
    }

    /** A live interruption is about to be reported: drop any pending mark. */
    fun markLive() {
        consumed = raised
    }

    /**
     * Called by the collector for each `true` emission: true when it was a
     * re-detection (then the mark is consumed), false for a live interruption.
     */
    fun consumeIsRedetection(): Boolean {
        val pending = raised
        if (pending == consumed) return false
        consumed = pending
        return true
    }
}
