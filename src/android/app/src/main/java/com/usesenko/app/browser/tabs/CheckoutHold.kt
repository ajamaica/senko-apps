package com.usesenko.app.browser

/**
 * The checkout hold of one [BrowserTabPool]: from the tap on a checkout card's "Pay in browser" until the person's next
 * message is in a chat that uses the pool, Senko neither touches nor looks at the pool's tabs, so the card's promise that
 * Senko never sees the payment card is kept. Closing the browser doesn't end it. Any thread.
 */
class CheckoutHold {
    companion object {
        private const val INSTRUCTION =
            "the person is paying on the shop's page. Ask whether they paid; you can use the browser again after they answer."

        /** What Senko reads for every browser action during the hold: no page text, title, address or picture. */
        const val NOT_RUN = "Not run: $INSTRUCTION"

        /** What Senko reads for an action that was already running at the tap: it was done, and what it returned is withheld. */
        const val LEFT_OUT = "Result left out: $INSTRUCTION"

        internal val REFUSAL = BrowserActionResult(NOT_RUN, success = false)
    }

    /** One tap on "Pay in browser". The person's next message carries it, and ends the hold once it is in the conversation. */
    class Tap internal constructor(private val hold: CheckoutHold) {
        /** Ends the hold, unless a later tap set it again. */
        fun end() = hold.end(this)
    }

    @Volatile private var latest: Tap? = null

    @Volatile var isSet = false
        private set

    /** The tap being held for; null when the hold isn't set. */
    val tap: Tap? get() = latest.takeIf { isSet }

    @Synchronized fun set() {
        // In this order: a [guard] that starts in between sees the hold.
        isSet = true
        latest = Tap(this)
    }

    @Synchronized private fun end(tap: Tap) {
        if (latest === tap) isSet = false
    }

    /**
     * What [block] returned, or [held] when the hold is set: then [block] doesn't run. A hold that started while [block]
     * ran answers [leftOut] of the result, even if it ended meanwhile, since the result may show the page being paid on.
     */
    internal suspend fun <T> guard(held: T, leftOut: (T) -> T = { held }, block: suspend () -> T): T {
        val before = latest
        if (isSet) return held
        val result = block()
        return if (isSet || latest !== before) leftOut(result) else result
    }
}
