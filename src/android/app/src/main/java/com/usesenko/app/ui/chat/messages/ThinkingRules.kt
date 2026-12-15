package com.usesenko.app.ui.chat.messages

import androidx.compose.runtime.State
import androidx.compose.runtime.snapshotFlow
import com.usesenko.app.ui.chat.AssistantBlock
import com.usesenko.app.ui.chat.ToolBlockStatus
import kotlinx.coroutines.flow.Flow

/**
 * The "Deep Thinking" block: when it opens and closes, and how much of a long
 * reasoning text it lays out (Compose measures the whole string, so a
 * 200k-character block would freeze the list).
 */
internal object ThinkingRules {

    /** Characters laid out inline; longer text shows its tail. */
    const val WINDOW = 8000

    /** Above this, the text is only shown in the full-content viewer. */
    const val HARD_CAP = 100_000

    /** How far past the cut a newline may be to start the tail on a whole line. */
    const val LINE_SNAP = 200

    /** Height (dp) the inline scroller grows to before it scrolls. */
    const val MAX_HEIGHT_DP = 300

    /** Distance (px) from the bottom that still counts as following the stream. */
    const val FOLLOW_SLACK_PX = 4

    /** The character count in the header: "950", "1K", "12K". */
    fun countLabel(chars: Int): String = if (chars >= 1000) "${chars / 1000}K" else "$chars"

    fun overHardCap(chars: Int): Boolean = chars > HARD_CAP

    /** A block opens by itself only when it is the newest, still streaming, and the setting allows it. */
    fun opensExpanded(autoExpand: Boolean, isLast: Boolean, isStreaming: Boolean): Boolean =
        autoExpand && isLast && isStreaming

    /** When its stream ends a block closes, unless the reader has opened or closed it by hand. */
    fun closesWhenIdle(isStreaming: Boolean, userTouched: Boolean): Boolean = !isStreaming && !userTouched

    /** The small spinner replaces the Senko mark while streaming, until the block is marked done. */
    fun showsSpinner(isStreaming: Boolean, status: ToolBlockStatus?): Boolean =
        isStreaming && status != ToolBlockStatus.SUCCESS

    /** The tail actually rendered, and whether it was cut. */
    data class Window(val text: String, val truncated: Boolean) {
        /** Arguments of "Showing last %1\$dK of %2\$dK characters". */
        fun hintArgs(totalChars: Int): Pair<Int, Int> = text.length / 1000 to totalChars / 1000
    }

    /** The last [WINDOW] characters of [content], starting after a newline when one is near the cut. */
    fun window(content: String): Window {
        if (content.length <= WINDOW) return Window(content, truncated = false)
        val cut = content.length - WINDOW
        val newline = content.indexOf('\n', cut)
        val start = if (newline >= cut && newline < cut + LINE_SNAP) newline + 1 else cut
        return Window(content.substring(start), truncated = true)
    }

    /**
     * A programmatic scroll during a drag or fling would lose to it and end the follow loop, so
     * it only runs when the reader is at rest.
     */
    fun followsBottom(awayFromBottom: Boolean, scrollInProgress: Boolean): Boolean =
        !awayFromBottom && !scrollInProgress

    /**
     * Whether auto-follow is paused after a scroll update: a drag that leaves a
     * gap pauses it, being back at the bottom resumes it, anything else keeps
     * the previous answer.
     */
    fun scrolledAway(wasAway: Boolean, scroll: Int, maxScroll: Int, dragging: Boolean): Boolean {
        val gap = (maxScroll - scroll).coerceAtLeast(0)
        return when {
            dragging && gap > FOLLOW_SLACK_PX -> true
            gap <= FOLLOW_SLACK_PX -> false
            else -> wasAway
        }
    }
}

/**
 * Emits when a streaming block's text or its scroller's end moves. [block] must be state: a plain
 * parameter never changes inside the flow, which is how the follow once went dead. The end moves
 * a layout after the text does, and only then can the scroller reach it.
 */
internal fun thinkingFollowTicks(block: State<AssistantBlock>, maxScroll: () -> Int): Flow<Pair<Int, Int>> =
    snapshotFlow { block.value.content.length to maxScroll() }
