package com.usesenko.app.ui.chat.core

/**
 * The context estimate corrected by what the provider counted. Mirrors iOS
 * `ContextTokenEstimate.measured`.
 */
internal object ContextMeasure {

    /** What a provider counted for a request, beside what the estimate made of the same request. */
    data class Reading(val reported: Int, val estimated: Int)

    /**
     * [estimate] corrected by the provider's last [reading].
     *
     * The estimate runs low on code, JSON and scripts that take more than a
     * token per 3.5 characters; the provider's count is exact, but only for
     * the request it answered — it misses the tool results added since. So
     * the shortfall the reading shows is added to today's estimate: in full
     * while the request has only grown since (which makes the result the
     * reading plus the estimate of what was added), and in proportion once it
     * has shrunk (after a compaction or an offload). A reading no higher than
     * its estimate changes nothing, and the shortfall counts up to three
     * times that estimate, so a provider that reports nonsense cannot keep a
     * chat compacting.
     */
    fun measured(estimate: Int, reading: Reading?): Int {
        if (reading == null || reading.estimated <= 0 || reading.reported <= reading.estimated) return estimate
        val shortfall = minOf(reading.reported.toLong() - reading.estimated, reading.estimated.toLong() * 3)
        if (estimate >= reading.estimated) return (estimate + shortfall).coerceAtMost(Int.MAX_VALUE.toLong()).toInt()
        return estimate + (shortfall.toDouble() * maxOf(0, estimate) / reading.estimated).toInt()
    }

    /**
     * About 3.5 characters a token, except in runs of 64 characters or more
     * without a word break (base64, encrypted payloads), which take about
     * three tokens for four characters. Mirrors iOS `ContextTokenEstimate.textTokens`.
     */
    fun textTokens(text: String): Int {
        var plain = 0
        var dense = 0
        var run = 0
        for (char in text) {
            // Space, tab, line feed, carriage return.
            if (char == ' ' || char in '\t'..'\r') {
                if (run >= 64) dense += run else plain += run
                plain += 1
                run = 0
            } else {
                run += 1
            }
        }
        if (run >= 64) dense += run else plain += run
        return (plain / 3.5).toInt() + dense * 3 / 4
    }
}
