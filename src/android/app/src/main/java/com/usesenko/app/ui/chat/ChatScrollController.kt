package com.usesenko.app.ui.chat

import androidx.compose.foundation.gestures.scrollBy
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.Stable
import androidx.compose.runtime.State
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.snapshots.SnapshotStateMap
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.dp
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.ui.chat.screen.ChatScrollRules
import com.usesenko.app.ui.chat.screen.ListRow
import com.usesenko.app.ui.chat.screen.UpButton
import com.usesenko.app.ui.chat.screen.UpTarget
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * The message list's scroll state and every programmatic move it makes. The rules (when to pin,
 * when the reader is "away") are [ChatScrollRules]; this holds the state they read and performs
 * the scrolls, each logged with its source under "ScrollSrc" so a positioning regression can be
 * traced to the code path that moved the list.
 */
@Stable
internal class ChatScrollController(
    val listState: LazyListState,
    private val nearBottomPx: Float,
    /** The reader's intent to stay where they scrolled (userScrolledAway). */
    val away: MutableState<Boolean>,
    /** When the last finger drag on the list ended. */
    val lastDragEndMs: MutableState<Long>,
    /** When the last user message landed in the list (send grace for pins). */
    val lastUserAppendMs: MutableState<Long>,
    /** When the last stream ended (its final reflow is not intent). */
    val lastStreamEndMs: MutableState<Long>,
    /** A finger is dragging the list right now (programmatic scrolls never set this). */
    val dragging: MutableState<Boolean>,
    /** The user turn the up button last landed on; cleared by drags, sends and the down button. */
    val lastJumpedUserId: MutableState<String?>,
    /** The trailing row last pinned for, so each new tool / typing row is followed once. */
    val lastTrailingPinKey: MutableState<String?>,
    /** Every row height seen so far, by index: the streaming glide sizes its steps from their mean. */
    val itemSizes: SnapshotStateMap<Int, Int>,
) {
    val nearBottom: State<Boolean> = derivedStateOf {
        ChatScrollRules.isNearBottom(listState.firstVisibleItemIndex, listState.firstVisibleItemScrollOffset, nearBottomPx)
    }

    val overflows: State<Boolean> = derivedStateOf {
        val info = listState.layoutInfo
        ChatScrollRules.overflows(
            listState.canScrollForward, listState.canScrollBackward, info.totalItemsCount,
            info.visibleItemsInfo.map { it.size }, info.viewportStartOffset, info.viewportEndOffset,
        )
    }

    val meanSize: State<Int> = derivedStateOf { ChatScrollRules.meanSize(itemSizes.values) }

    suspend fun scrollTo(source: String, index: Int, offset: Int = 0) {
        AppLogger.debug(
            "ScrollSrc",
            "scrollToItem src=$source idx=$index off=$offset canBwd=${listState.canScrollBackward} firstIdx=${listState.firstVisibleItemIndex} " +
                "firstOff=${listState.firstVisibleItemScrollOffset} inProgress=${listState.isScrollInProgress}",
        )
        runCatching { listState.scrollToItem(index, offset) }
    }

    suspend fun scrollBy(source: String, delta: Float) {
        AppLogger.debug(
            "ScrollSrc",
            "scrollBy src=$source delta=$delta canBwd=${listState.canScrollBackward} firstIdx=${listState.firstVisibleItemIndex} " +
                "firstOff=${listState.firstVisibleItemScrollOffset}",
        )
        runCatching { listState.scrollBy(delta) }
    }

    /** The bottom, then again a moment later for rows (a "thinking" indicator) that mount late. */
    suspend fun pinTwice(source: String) {
        scrollTo("$source/initial", 0)
        delay(ChatScrollRules.SECOND_PIN_DELAY_MS)
        scrollTo("$source/settle", 0)
    }

    /** A new turn starts at the user's request: follow it. */
    fun followNewTurn(scope: CoroutineScope, source: String) {
        away.value = false
        scope.launch { pinTwice(source) }
    }

    /** The down button: the intent is unambiguous, so it is cleared at once (the button hides). */
    fun jumpToBottom(scope: CoroutineScope) {
        away.value = false
        lastJumpedUserId.value = null
        scope.launch {
            scrollTo("FAB-DOWN", 0)
            delay(ChatScrollRules.SECOND_PIN_DELAY_MS)
            scrollTo("FAB-DOWN/settle", 0)
        }
    }

    /**
     * The up button: back one user turn ([UpButton]). It arms [away] like a drag would (its
     * scrollToItem never reports a scroll in progress, so nothing else would), then finds the target
     * bubble by its row key, sweeping the list when it is off screen and restoring the position when
     * it never shows, and lands its top edge just under the floating header.
     */
    suspend fun stepBackOneTurn(messages: List<ChatMessage>) {
        val info = listState.layoutInfo
        val rows = info.visibleItemsInfo.map { ListRow(it.index, it.key, it.offset, it.size) }
        val target = when (val t = UpButton.target(messages, rows, info.viewportStartOffset, info.viewportEndOffset, lastJumpedUserId.value)) {
            UpTarget.None -> return
            UpTarget.OldestRow -> {
                scrollTo("FAB-UP/no-user-turns", maxOf(info.totalItemsCount - 1, 0))
                return
            }
            is UpTarget.Turn -> t.userMessageId
        }
        val key = UpButton.USER_KEY + target
        fun indexOnScreen(): Int? = listState.layoutInfo.visibleItemsInfo.firstOrNull { it.key == key }?.index
        val restoreIndex = listState.firstVisibleItemIndex
        val restoreOffset = listState.firstVisibleItemScrollOffset
        val found = UpButton.seek(
            totalItems = info.totalItemsCount,
            targetIndexNow = indexOnScreen(),
            scrollTo = { scrollTo("FAB-UP/seek", it) },
            targetIndex = ::indexOnScreen,
            highestVisibleIndex = { listState.layoutInfo.visibleItemsInfo.maxByOrNull { it.index }?.index },
        )
        if (found == null) {
            scrollTo("FAB-UP/restore", restoreIndex, restoreOffset)
            return
        }
        lastJumpedUserId.value = target
        // Materialise the row first: its height is part of the landing offset.
        scrollTo("FAB-UP/turn-walk", found)
        val rowSize = listState.layoutInfo.visibleItemsInfo.firstOrNull { it.key == key }?.size ?: 0
        val offset = UpButton.topAlignedOffset(rowSize, listState.layoutInfo.viewportSize.height, listState.layoutInfo.beforeContentPadding)
        scrollTo("FAB-UP/turn-walk-top", found, offset)
    }
}

/** The screen's scroll controller; its flags outlive a session switch, the turn walk does not. */
@Composable
internal fun rememberChatScrollController(listState: LazyListState, sessionId: String): ChatScrollController {
    val nearBottomPx = with(LocalDensity.current) { ChatScrollRules.NEAR_BOTTOM_DP.dp.toPx() }
    val flags = remember { ScrollFlags() }
    val lastJumped = remember(sessionId) { mutableStateOf<String?>(null) }
    val lastPinned = remember(sessionId) { mutableStateOf<String?>(null) }
    val sizes = remember(listState) { mutableStateMapOf<Int, Int>() }
    return remember(listState, nearBottomPx, flags, lastJumped, lastPinned, sizes) {
        ChatScrollController(
            listState, nearBottomPx, flags.away, flags.lastDragEndMs, flags.lastUserAppendMs, flags.lastStreamEndMs,
            flags.dragging, lastJumped, lastPinned, sizes,
        )
    }
}

private class ScrollFlags {
    val away = mutableStateOf(false)
    val lastDragEndMs = mutableStateOf(0L)
    val lastUserAppendMs = mutableStateOf(0L)
    val lastStreamEndMs = mutableStateOf(0L)
    val dragging = mutableStateOf(false)
}
