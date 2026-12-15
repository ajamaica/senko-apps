package com.usesenko.app.ui.chat.core

/**
 * How often a streaming reply is republished to the UI side channel
 * (iOS AIChatViewModel+SSEStream dual-path flush).
 *
 * Path 1 is time based: the longer the reply, the less often it is
 * re-rendered, because each re-render re-parses more markdown. Path 2 flushes
 * on a line break once enough new text has arrived, but only for short
 * documents so dense box-drawing output cannot pin the rate to every token.
 */
internal object StreamFlushPolicy {

    /** New characters needed before a line break forces a flush. */
    const val NEWLINE_MIN_CHARS = 50

    /** Documents longer than this never take the line-break fast path. */
    const val NEWLINE_MAX_LEN = 5_000

    /** Upper bounds (exclusive) of each length tier and its interval in ms. */
    private val tiers: List<Pair<Int, Long>> = listOf(
        500 to 200L,
        2_000 to 300L,
        32_000 to 500L,
        64_000 to 1_000L,
        128_000 to 1_500L,
    )

    private const val LONGEST_INTERVAL_MS = 2_000L

    /** Minimum gap between flushes for a reply of [length] characters. */
    fun intervalMs(length: Int): Long =
        tiers.firstOrNull { (limit, _) -> length < limit }?.second ?: LONGEST_INTERVAL_MS
}
