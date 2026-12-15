package com.usesenko.app.ui.chat.engine.lifecycle

import com.usesenko.app.ui.chat.AssistantBlock
import com.usesenko.app.ui.chat.StreamingDelta
import com.usesenko.app.ui.chat.core.StreamFlushPolicy

/**
 * Whether a streaming update must reach the side channel now, or may wait
 * for the trailing publish. Structural changes (blocks added, the waiting
 * flag, a tool's status) always go out at once; text alone goes out on the
 * time interval, or early on a line break in a short reply.
 */
internal object StreamPublishRule {

    /** Shortest wait a trailing publish is scheduled for. */
    const val MIN_TRAILING_DELAY_MS = 16L

    /**
     * @param published what the side channel shows now for this message, or null.
     * @param firstUpdate no throttle state existed for this message yet.
     * @param sinceLastPublishMs time since the last publish.
     * @param lastPublishedLength length of the text at the last publish.
     * @param intervalMs the throttle interval for the current text length.
     */
    fun publishNow(
        content: String,
        blocks: List<AssistantBlock>,
        awaiting: Boolean,
        published: StreamingDelta?,
        firstUpdate: Boolean,
        sinceLastPublishMs: Long,
        lastPublishedLength: Int,
        intervalMs: Long,
    ): Boolean {
        if (firstUpdate || published == null) return true
        if (published.toolBlocks.size != blocks.size) return true
        if (published.isAwaitingModelResponse != awaiting) return true
        if (toolStatusChanged(published.toolBlocks, blocks)) return true
        if (sinceLastPublishMs >= intervalMs) return true
        return lineBreakArrived(content, lastPublishedLength)
    }

    /** Same-size block lists: true at the first index whose tool status differs. */
    private fun toolStatusChanged(was: List<AssistantBlock>, now: List<AssistantBlock>): Boolean {
        for (i in was.indices) {
            if (was[i].toolStatus != now[i].toolStatus) return true
        }
        return false
    }

    private fun lineBreakArrived(content: String, lastPublishedLength: Int): Boolean {
        if (content.length >= StreamFlushPolicy.NEWLINE_MAX_LEN) return false
        val from = lastPublishedLength.coerceIn(0, content.length)
        if (content.length - from < StreamFlushPolicy.NEWLINE_MIN_CHARS) return false
        return content.indexOf('\n', from) >= 0
    }

    /** How long a trailing publish waits: the rest of the interval, at least [MIN_TRAILING_DELAY_MS]. */
    fun trailingDelayMs(intervalMs: Long, sinceLastPublishMs: Long): Long =
        maxOf(MIN_TRAILING_DELAY_MS, intervalMs - sinceLastPublishMs)
}
