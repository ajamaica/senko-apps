package com.usesenko.app.browser

import java.util.concurrent.atomic.AtomicInteger

/**
 * The checkout hold of one [BrowserTabPool]: from the tap on a checkout card's "Pay in browser" until the person's next
 * message in a chat that uses the pool, Senko neither touches nor looks at the pool's tabs, so the card's promise that
 * Senko never sees the payment card is kept. Closing the browser doesn't end it. Any thread.
 */
class CheckoutHold {
    companion object {
        /** What Senko reads for every browser action during the hold: no page text, title, address or picture. */
        const val NOT_RUN =
            "Not run: the person is paying on the shop's page. Ask whether they paid; you can use the browser again after they answer."

        internal val REFUSAL = BrowserActionResult(NOT_RUN, success = false)
    }

    private val taps = AtomicInteger()

    @Volatile var isSet = false
        private set

    fun set() {
        taps.incrementAndGet()
        isSet = true
    }

    fun clear() {
        isSet = false
    }

    /**
     * What [block] returned, or [held] when the hold is set: then [block] doesn't run. A hold that started while [block]
     * ran also answers [held], even if it ended meanwhile, since the result may show the page being paid on.
     */
    internal suspend fun <T> guard(held: T, block: suspend () -> T): T {
        val before = taps.get()
        if (isSet) return held
        val result = block()
        return if (isSet || taps.get() != before) held else result
    }
}
