package com.usesenko.app.ui.chat.screen

import com.usesenko.app.ui.chat.AssistantBlock
import com.usesenko.app.ui.chat.ChatMessage
import com.usesenko.app.ui.chat.FlatChatItem
import com.usesenko.app.ui.chat.ScrollFollowKey
import com.usesenko.app.ui.chat.StreamingDelta
import com.usesenko.app.ui.chat.core.UserTurnWalk
import com.usesenko.app.ui.chat.mergeStreamingOverlay

/**
 * When the chat list follows the conversation and when it leaves the reader alone.
 *
 * The list is reverseLayout: row 0 is the newest, at the visual bottom. "Away" is the reader's
 * intent to stay where they scrolled (userScrolledAway); it is set by gestures and position, never
 * by content growth, and cleared by sends, the down button and genuine returns to the bottom. Every
 * programmatic pin checks it and the time since the last drag ended ([QUIET_AFTER_DRAG_MS]) so it
 * never fights a finger.
 */
internal object ChatScrollRules {

    /** "At the bottom": within 32 dp of row 0's resting place (T128). */
    const val NEAR_BOTTOM_DP = 32f
    /** No programmatic pin this soon after a drag ended (a fling's settle, T196). */
    const val QUIET_AFTER_DRAG_MS = 1_000L
    /** Returning to the bottom re-engages following only right after a drag (stream-end reflow guard). */
    const val REENGAGE_AFTER_DRAG_MS = 1_500L
    /** After a user message lands, pins skip the at-bottom check this long (SEND_FOLLOW_GRACE_MS). */
    const val SEND_GRACE_MS = 2_000L
    /** After a stream ends, leaving the bottom is still reflow, not intent (STREAM_END_ARM_GRACE_MS). */
    const val STREAM_END_GRACE_MS = 1_500L
    const val STREAM_END_SETTLE_MS = 220L
    const val STREAM_END_VERIFY_MS = 900L
    const val FOLLOW_SAMPLE_MS = 120L
    const val SECOND_PIN_DELAY_MS = 100L

    fun isNearBottom(firstIndex: Int, firstOffset: Int, thresholdPx: Float): Boolean =
        firstIndex == 0 && firstOffset <= thresholdPx.toInt()

    /** Whether the list is taller than its viewport; short chats never show the down button. */
    fun overflows(canScrollForward: Boolean, canScrollBackward: Boolean, totalItems: Int, visibleSizes: List<Int>, viewportStart: Int, viewportEnd: Int): Boolean =
        canScrollForward || canScrollBackward || totalItems > visibleSizes.size || visibleSizes.sum() > viewportEnd - viewportStart

    /** Integer mean of the row heights seen so far; 0 before any. */
    fun meanSize(sizes: Collection<Int>): Int = if (sizes.isEmpty()) 0 else sizes.sum() / sizes.size

    fun awayAfterDragStop(nearBottom: Boolean): Boolean = !nearBottom

    /** Back at the bottom: following resumes only when a drag brought the reader there. */
    fun awayOnReachingBottom(nearBottom: Boolean, away: Boolean, nowMs: Long, lastDragEndMs: Long): Boolean =
        if (nearBottom && away) nowMs - lastDragEndMs > REENGAGE_AFTER_DRAG_MS else away

    /** The keyboard opening or closing can fake a drag; at the bottom that intent is cleared. */
    fun awayAfterImeChange(away: Boolean, nearBottom: Boolean): Boolean = away && !nearBottom

    private fun quiet(nowMs: Long, lastDragEndMs: Long): Boolean = nowMs - lastDragEndMs >= QUIET_AFTER_DRAG_MS

    private fun inSendGrace(nowMs: Long, lastUserAppendMs: Long): Boolean =
        lastUserAppendMs > 0L && nowMs - lastUserAppendMs <= SEND_GRACE_MS

    fun followAllowed(streaming: Boolean, away: Boolean, scrolling: Boolean, nowMs: Long, lastDragEndMs: Long): Boolean =
        streaming && !away && !scrolling && quiet(nowMs, lastDragEndMs)

    enum class FollowMove { NONE, SNAP, GLIDE }

    /** Off the bottom the follow glides; before any row was measured it snaps instead. */
    fun followMove(firstIndex: Int, firstOffset: Int, meanSize: Int): FollowMove = when {
        firstIndex == 0 && firstOffset == 0 -> FollowMove.NONE
        meanSize <= 0 -> FollowMove.SNAP
        else -> FollowMove.GLIDE
    }

    /**
     * One frame of the ease-out glide: 22% of the estimated distance, at least 14 px and at most 40%
     * of a mean row (kept within 28–80 px) so a frame never jumps a whole row.
     */
    fun glideStep(firstIndex: Int, firstOffset: Int, meanSize: Int): Float {
        val mean = maxOf(meanSize.toFloat(), 1f)
        val ceiling = (mean * 0.40f).coerceIn(28f, 80f)
        val remaining = firstIndex * mean + firstOffset
        return (remaining * 0.22f).coerceIn(14f, ceiling)
    }

    const val GLIDE_MAX_FRAMES = 120

    /**
     * What the follow watches: the newest reply as streamed (count of messages, characters of the
     * reply and its blocks, tool count, awaiting flag, and an FNV-1a signature of every block's id,
     * kind, status and length), so a tool flipping RUNNING→SUCCESS wakes it as much as new text does.
     */
    fun followKey(messages: List<ChatMessage>, stream: Map<String, StreamingDelta>): ScrollFollowKey? {
        val shown = if (stream.isEmpty()) messages else mergeStreamingOverlay(messages, stream)
        val reply = shown.lastOrNull { it.role == "assistant" } ?: return null
        val signature = reply.toolBlocks.fold(FNV_OFFSET) { acc, block -> blockSignature(acc, block) }
        return ScrollFollowKey(
            lastIndex = shown.lastIndex,
            growth = reply.content.length + reply.toolBlocks.sumOf { it.content.length.toLong() },
            toolBlockCount = reply.toolBlocks.size,
            awaiting = reply.isAwaitingModelResponse,
            blockSig = signature,
        )
    }

    private const val FNV_OFFSET = 1469598103934665603L
    private const val FNV_PRIME = 1099511628211L

    private fun blockSignature(seed: Long, block: AssistantBlock): Long {
        val parts = longArrayOf(
            block.id.hashCode().toLong(),
            block.kind.hashCode().toLong(),
            block.toolStatus?.ordinal?.toLong() ?: -1L,
            block.content.length.toLong(),
        )
        var h = seed
        for (p in parts) h = (h xor p) * FNV_PRIME
        return h
    }

    fun streamEndPinAllowed(away: Boolean, scrolling: Boolean, nowMs: Long, lastDragEndMs: Long): Boolean =
        !away && !scrolling && quiet(nowMs, lastDragEndMs)

    /** The second stream-end check: re-pin only if the anchor moved off row 0 and no drag is recent. */
    fun lateRepinNeeded(away: Boolean, scrolling: Boolean, firstIndex: Int, nowMs: Long, lastDragEndMs: Long): Boolean =
        !away && !scrolling && firstIndex != 0 && nowMs - lastDragEndMs > REENGAGE_AFTER_DRAG_MS

    /**
     * The layout safety net: rows inserted at index 0 can leave row 0 below the viewport (negative
     * offset) while the reader was at the bottom. Only that is corrected — a tall row 0 anchored at
     * the bottom is fine.
     */
    fun bottomRowDrifted(away: Boolean, scrolling: Boolean, nearBottom: Boolean, bottomRowOffset: Int?): Boolean =
        !away && !scrolling && nearBottom && (bottomRowOffset ?: 0) < 0

    /** After a scroll gesture (drag and fling) ends: re-pin while streaming, re-arm when it flung away. */
    data class ScrollEnded(val repin: Boolean, val away: Boolean)

    fun onScrollEnded(away: Boolean, nearBottom: Boolean, streaming: Boolean): ScrollEnded =
        ScrollEnded(repin = !away && nearBottom && streaming, away = away || !nearBottom)

    /** Leaving the bottom outside a gesture arms the intent, unless content growth explains it. */
    sealed interface LeftBottom {
        data object Armed : LeftBottom
        data class Suppressed(val reason: String) : LeftBottom
        data object Unchanged : LeftBottom
    }

    fun onLeftBottom(nearBottom: Boolean, away: Boolean, streaming: Boolean, nowMs: Long, lastStreamEndMs: Long): LeftBottom {
        if (nearBottom) return LeftBottom.Unchanged
        val sinceEnd = nowMs - lastStreamEndMs
        val reflow = lastStreamEndMs > 0L && sinceEnd <= STREAM_END_GRACE_MS
        return when {
            streaming -> LeftBottom.Suppressed("streaming content growth")
            reflow -> LeftBottom.Suppressed("stream-end reflow (+${sinceEnd}ms)")
            away -> LeftBottom.Unchanged
            else -> LeftBottom.Armed
        }
    }

    /**
     * The trailing-row pin: once per new tool, typing or queued-bubble row at the bottom, while the
     * reader follows (inside the send grace or during a stream). Returns the scroll source, or null.
     */
    fun trailingPin(
        newest: FlatChatItem?,
        lastPinnedKey: String?,
        away: Boolean,
        scrolling: Boolean,
        nowMs: Long,
        lastDragEndMs: Long,
        lastUserAppendMs: Long,
        streaming: Boolean,
    ): String? {
        val pinnable = newest is FlatChatItem.AssistantToolUse || newest is FlatChatItem.AssistantTyping ||
            (newest is FlatChatItem.UserBubble && newest.message.isQueued)
        if (!pinnable || newest!!.key == lastPinnedKey) return null
        if (away || scrolling || !quiet(nowMs, lastDragEndMs)) return null
        if (!inSendGrace(nowMs, lastUserAppendMs) && !streaming) return null
        return "trailing-row/${newest.contentType}"
    }

    /** The bottom reserve changed (tool bar in or out): re-pin when following. */
    fun reservePin(away: Boolean, nearBottom: Boolean, nowMs: Long, lastUserAppendMs: Long): String? {
        if (away) return null
        val grace = lastUserAppendMs > 0L && nowMs - lastUserAppendMs in 0..SEND_GRACE_MS
        return when {
            nearBottom -> "reserve-change/near-bottom"
            grace -> "reserve-change/send-grace"
            else -> null
        }
    }
}

/** The floating tool bar over the bottom of the list, and the space the list keeps for it. */
internal object FloatingTools {

    /** The thumbnail's height: what the bar visually covers above the composer. */
    const val OVERLAY_DP = 65f
    const val OVERLAY_GAP_DP = 14f
    const val PLAIN_GAP_DP = 20f

    private fun isFloating(block: AssistantBlock): Boolean =
        block.toolStatus != null && block.kind != "thinking" && block.kind != "info"

    /** Every reply's tool calls in order, live ones included (the bar and the tool sheet show these). */
    fun blocks(messages: List<ChatMessage>, stream: Map<String, StreamingDelta>): List<AssistantBlock> {
        val shown = if (stream.isEmpty()) messages else mergeStreamingOverlay(messages, stream)
        return shown.asSequence().filter { it.role == "assistant" }.flatMap { it.toolBlocks.asSequence() }.filter(::isFloating).toList()
    }

    fun present(messages: List<ChatMessage>, stream: Map<String, StreamingDelta>, streaming: Boolean): Boolean {
        if (!streaming) return false
        val shown = if (stream.isEmpty()) messages else mergeStreamingOverlay(messages, stream)
        return shown.any { m -> m.role == "assistant" && m.toolBlocks.any(::isFloating) }
    }

    fun bottomReserveDp(present: Boolean): Float = if (present) OVERLAY_DP + OVERLAY_GAP_DP else PLAIN_GAP_DP

    fun barShown(streaming: Boolean, blockCount: Int): Boolean = streaming && blockCount > 0
}

/** The two round scroll buttons at the conversation's bottom-right. */
internal object ScrollButtons {

    const val SIZE_DP = 36f
    private const val CLEAR_OF_TOOL_BAR_DP = 80f
    private const val PLAIN_BOTTOM_DP = 8f
    /** The up button sits one button (36) and a 10 dp gap above the down button's slot. */
    private const val STACK_DP = 46f
    private const val END_DP = 12f

    fun upShown(hasMessages: Boolean, nearBottom: Boolean): Boolean = hasMessages && !nearBottom

    fun downShown(away: Boolean, overflows: Boolean, hasMessages: Boolean): Boolean = away && overflows && hasMessages

    fun bottomDp(toolBarBlocks: Boolean, up: Boolean): Float =
        (if (toolBarBlocks) CLEAR_OF_TOOL_BAR_DP else PLAIN_BOTTOM_DP) + (if (up) STACK_DP else 0f)

    /** On a pane wider than the content cap the buttons follow the centred column's edge. */
    fun endDp(paneWidthDp: Float, contentCapDp: Float = 900f): Float = END_DP + maxOf(0f, (paneWidthDp - contentCapDp) / 2)
}

/** One row of the list as the up button sees it. */
internal data class ListRow(val index: Int, val key: Any?, val offset: Int, val size: Int)

/** What a tap on the up button aims at. */
internal sealed interface UpTarget {
    /** Nothing laid out yet. */
    data object None : UpTarget
    /** No user turn at all: go to the oldest row. */
    data object OldestRow : UpTarget
    data class Turn(val userMessageId: String) : UpTarget
}

/**
 * The up button walks back one user turn per tap ([UserTurnWalk]), reading the viewport before any
 * seek moves it: the top row is the LOWEST visible index (the list renders newest at the top of
 * its index space), and a user bubble entirely inside the viewport counts as already seen.
 */
internal object UpButton {

    fun target(messages: List<ChatMessage>, visible: List<ListRow>, viewportStart: Int, viewportEnd: Int, lastJumpedUserId: String?): UpTarget {
        if (visible.isEmpty()) return UpTarget.None
        val turns = messages.map { UserTurnWalk.Turn(it.id, it.role == "user") }
        val topKey = visible.minByOrNull { it.index }?.key as? String
        val seen = fullyVisibleUserIds(visible, viewportStart, viewportEnd)
        val id = UserTurnWalk.target(turns, topKey, lastJumpedUserId, seen) ?: return UpTarget.OldestRow
        return UpTarget.Turn(id)
    }

    fun fullyVisibleUserIds(visible: List<ListRow>, viewportStart: Int, viewportEnd: Int): Set<String> =
        visible.mapNotNullTo(HashSet()) { row ->
            val key = row.key as? String ?: return@mapNotNullTo null
            val inside = row.offset >= viewportStart && row.offset + row.size <= viewportEnd
            if (inside && key.startsWith(USER_KEY)) key.removePrefix(USER_KEY).ifEmpty { null } else null
        }

    const val USER_KEY = "user:"
    const val MAX_SEEK_STEPS = 200

    /** The scrollOffset that rests a target row of [rowSize] with its top under the floating header. */
    fun topAlignedOffset(rowSize: Int, viewportHeight: Int, beforeContentPadding: Int): Int =
        rowSize - viewportHeight + beforeContentPadding

    /**
     * Finds the row with [targetIndexNow] (null when it is off screen) by sweeping the list from row 0:
     * each step jumps past everything already inspected. Returns the found index or null after
     * [MAX_SEEK_STEPS] or the end of the list.
     */
    suspend fun seek(
        totalItems: Int,
        targetIndexNow: Int?,
        scrollTo: suspend (Int) -> Unit,
        targetIndex: () -> Int?,
        highestVisibleIndex: () -> Int?,
    ): Int? {
        if (targetIndexNow != null) return targetIndexNow
        val last = maxOf(totalItems - 1, 0)
        var probe = 0
        var steps = 0
        while (probe <= last && steps < MAX_SEEK_STEPS) {
            steps++
            scrollTo(probe)
            targetIndex()?.let { return it }
            probe = (highestVisibleIndex() ?: probe) + 1
        }
        return null
    }
}
