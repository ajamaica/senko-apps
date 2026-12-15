package com.usesenko.app.decks

/**
 * Ask Senko's hold on an open deck, with its owner token (DeckModel.askHold / askRelease / askStep; the JVM tests' fake
 * editor uses the same class). Only the owner that took the hold may step under it or let it go, so a late step or
 * release from an older host (one abandoned when its deck closed mid-message) can never act under, or free, a newer
 * host's hold. Main thread.
 */
class AskHold {
    /** The owner holding the deck; null when nobody does. */
    var holder: Any? = null
        private set
    val holding: Boolean get() = holder != null

    /** [owner] takes the hold: false while anyone holds it. */
    fun take(owner: Any): Boolean {
        if (holder != null) return false
        holder = owner
        return true
    }

    /** [owner] lets go: true when it held the hold; another owner's release changes nothing. */
    fun release(owner: Any): Boolean {
        if (holder == null || holder !== owner) return false
        holder = null
        return true
    }

    /** Throws unless [owner] holds the deck: a step under someone else's hold is refused, changing nothing. */
    fun checkStep(owner: Any) {
        check(holder != null && holder === owner) { "Ask Senko isn't holding this presentation." }
    }
}
