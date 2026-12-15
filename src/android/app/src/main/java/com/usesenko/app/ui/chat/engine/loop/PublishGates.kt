package com.usesenko.app.ui.chat.engine.loop

/**
 * The loop's own pacing of what it hands to the side channel while a reply
 * streams (the side channel throttles again on its own). Both gates start
 * open, so the first text of an attempt and the first input delta after a
 * tool start go out at once. Times are milliseconds from any one clock.
 */
internal class TextGate {

    private var lastPublishAt: Long? = null

    /** Whether the iteration's text, now [length] chars with [unpublished] of them not yet shown, goes out. */
    fun opens(now: Long, length: Int, unpublished: Int, deltaHasLineFeed: Boolean): Boolean {
        val last = lastPublishAt ?: return true
        if (now - last >= intervalMs(length)) return true
        return deltaHasLineFeed && length < LINE_FEED_MAX_LENGTH && unpublished >= LINE_FEED_MIN_UNPUBLISHED
    }

    fun published(now: Long) {
        lastPublishAt = now
    }

    fun reset() {
        lastPublishAt = null
    }

    companion object {
        const val LINE_FEED_MAX_LENGTH = 5_000
        const val LINE_FEED_MIN_UNPUBLISHED = 50

        /** Gap between text publishes for a text of [length] chars. */
        fun intervalMs(length: Int): Long = when {
            length < 500 -> 150L
            length < 2_000 -> 300L
            length < 32_000 -> 500L
            length < 64_000 -> 1_000L
            length < 128_000 -> 1_500L
            else -> 2_000L
        }
    }
}

/**
 * Pacing of tool calls' streamed arguments, with one gate per kind: the file
 * writers (long arguments, 1 s) and every other tool (200 ms). A delta of one
 * kind never holds the other kind back.
 */
internal class InputGate {

    private var lastWriterPublishAt: Long? = null
    private var lastOtherPublishAt: Long? = null

    fun opens(now: Long, toolName: String): Boolean {
        val last = (if (isWriter(toolName)) lastWriterPublishAt else lastOtherPublishAt) ?: return true
        return now - last >= intervalMs(toolName)
    }

    fun published(now: Long, toolName: String) {
        if (isWriter(toolName)) lastWriterPublishAt = now else lastOtherPublishAt = now
    }

    /** Opens both gates. */
    fun reset() {
        lastWriterPublishAt = null
        lastOtherPublishAt = null
    }

    companion object {
        private fun isWriter(toolName: String) = toolName == "file_write" || toolName == "file_edit"

        fun intervalMs(toolName: String): Long = if (isWriter(toolName)) 1_000L else 200L
    }
}
