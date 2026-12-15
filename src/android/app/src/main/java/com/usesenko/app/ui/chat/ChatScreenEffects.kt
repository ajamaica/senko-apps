package com.usesenko.app.ui.chat

import androidx.compose.foundation.gestures.scrollBy
import androidx.compose.foundation.interaction.DragInteraction
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.State
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.withFrameNanos
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.ui.platform.LocalContext
import com.usesenko.app.R
import com.usesenko.app.diagnostics.PerfLongCtx
import com.usesenko.app.diagnostics.StreamPerfMonitor
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.share.PendingShare
import com.usesenko.app.share.ShareCoordinator
import com.usesenko.app.share.SharedShareStore
import com.usesenko.app.ui.chat.screen.ChatScrollRules
import com.usesenko.app.ui.chat.screen.DraftIntake
import com.usesenko.app.ui.chat.screen.FlattenPlan
import com.usesenko.app.ui.chat.screen.ShareIntake
import com.usesenko.app.ui.chat.screen.ShareIntakeEffects
import com.usesenko.app.ui.components.SenkoPassingNoteState
import com.usesenko.app.ui.theme.SenkoMotion
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.conflate
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.sample
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File

// The chat list's scroll-follow effects and the screen's off-main work. Each effect is one
// LaunchedEffect with the key it restarts on; its decision is a ChatScrollRules call.
//
// Background (T120 and later): reverseLayout keeps the bottom anchored for NEW rows, so the list is
// only moved programmatically on terminal events (a send, the keyboard, a stream ending) and to
// follow a reply that grows inside row 0 — never per token, never against a finger.

private fun now() = System.currentTimeMillis()

/** Remembers every row height that comes on screen (the glide's step size). */
@Composable
internal fun ChatItemSizeCacheEffect(scroll: ChatScrollController) {
    LaunchedEffect(scroll.listState) {
        snapshotFlow { scroll.listState.layoutInfo.visibleItemsInfo }.collect { rows ->
            for (row in rows) if (scroll.itemSizes[row.index] != row.size) scroll.itemSizes[row.index] = row.size
        }
    }
}

/** Traces both floating buttons' gates, for scroll-button reports. */
@Composable
internal fun ChatScrollButtonsTraceEffect(scroll: ChatScrollController, hasMessages: State<Boolean>) {
    LaunchedEffect(scroll.listState) {
        snapshotFlow {
            val near = scroll.nearBottom.value
            val up = !near && hasMessages.value
            val down = scroll.away.value && scroll.overflows.value && hasMessages.value
            "FABs up=$up down=$down | nearBottom=$near lastJumped=${scroll.lastJumpedUserId.value?.take(8)} scrolledAway=${scroll.away.value} " +
                "overflow=${scroll.overflows.value} canFwd=${scroll.listState.canScrollForward} canBwd=${scroll.listState.canScrollBackward}"
        }.collect { AppLogger.debug("ScrollFAB2", it) }
    }
}

/** A real finger drag: starts break the up button's walk; ends decide whether the reader left the bottom. */
@Composable
internal fun ChatDragTrackingEffect(scroll: ChatScrollController) {
    LaunchedEffect(scroll.listState) {
        scroll.listState.interactionSource.interactions.collect { interaction ->
            when (interaction) {
                is DragInteraction.Start -> {
                    scroll.dragging.value = true
                    scroll.lastJumpedUserId.value = null
                }
                is DragInteraction.Stop -> {
                    scroll.dragging.value = false
                    scroll.lastDragEndMs.value = now()
                    scroll.away.value = ChatScrollRules.awayAfterDragStop(scroll.nearBottom.value)
                }
                is DragInteraction.Cancel -> scroll.dragging.value = false
                else -> Unit
            }
        }
    }
}

/** Back at the bottom after a drag: follow again (a stream-end reflow landing there does not count). */
@Composable
internal fun ChatReachedBottomEffect(scroll: ChatScrollController) {
    val near = scroll.nearBottom.value
    LaunchedEffect(near) {
        scroll.away.value = ChatScrollRules.awayOnReachingBottom(near, scroll.away.value, now(), scroll.lastDragEndMs.value)
    }
}

/** The keyboard moving can fake a drag end; at the bottom that intent is dropped. */
@Composable
internal fun ChatImeMovedEffect(scroll: ChatScrollController, imeBottomPx: Int) {
    LaunchedEffect(imeBottomPx) {
        scroll.away.value = ChatScrollRules.awayAfterImeChange(scroll.away.value, scroll.nearBottom.value)
    }
}

/** Resume / retry / re-run start a turn without a new user row: the VM asks to follow it. */
@Composable
internal fun ChatForcedFollowEffect(scroll: ChatScrollController, viewModel: ChatViewModel) {
    LaunchedEffect(scroll.listState, viewModel) {
        viewModel.forceScrollToBottom.collect {
            scroll.away.value = false
            scroll.scrollTo("FORCE-SCROLL-TO-BOTTOM(resume/retry/rerun)", 0)
        }
    }
}

/** Every user message landing (any send path, the queue included) restores following and pins. */
@Composable
internal fun ChatUserMessageLandedEffect(scroll: ChatScrollController, messages: List<ChatMessage>) {
    LaunchedEffect(messages.size) {
        if (messages.lastOrNull()?.role != "user") return@LaunchedEffect
        scroll.lastUserAppendMs.value = now()
        scroll.away.value = false
        scroll.scrollTo("LE(messages.size)USER-SEND-SNAP", 0)
    }
}

/**
 * Follows a reply that grows inside row 0 (reverseLayout pins new rows, not taller ones): watches
 * [ChatScrollRules.followKey] over the live stream, sampled at 120 ms, and glides to the bottom a
 * bounded step per frame so the catch-up is always visibly animated.
 */
@Composable
internal fun ChatStreamingAutoFollowEffect(scroll: ChatScrollController, viewModel: ChatViewModel) {
    val messages by viewModel.uiMessages.collectAsState()
    val away by scroll.away
    LaunchedEffect(scroll.listState, away) {
        combine(snapshotFlow { messages }, viewModel.streamingById) { msgs, stream -> ChatScrollRules.followKey(msgs, stream) }
            .filterNotNull()
            .distinctUntilChanged()
            .conflate()
            .sample(ChatScrollRules.FOLLOW_SAMPLE_MS)
            .collect {
                val state = scroll.listState
                if (!ChatScrollRules.followAllowed(viewModel.isStreaming.value, scroll.away.value, state.isScrollInProgress, now(), scroll.lastDragEndMs.value)) return@collect
                when (ChatScrollRules.followMove(state.firstVisibleItemIndex, state.firstVisibleItemScrollOffset, scroll.meanSize.value)) {
                    ChatScrollRules.FollowMove.NONE -> Unit
                    // No row measured yet: a glide would under-shoot, so snap; the next sample glides.
                    ChatScrollRules.FollowMove.SNAP -> scroll.scrollTo("LE(streaming-content)cold", 0)
                    ChatScrollRules.FollowMove.GLIDE -> runCatching {
                        state.scroll {
                            var frames = 0
                            while ((state.firstVisibleItemIndex != 0 || state.firstVisibleItemScrollOffset != 0) && frames < ChatScrollRules.GLIDE_MAX_FRAMES) {
                                frames++
                                val step = ChatScrollRules.glideStep(state.firstVisibleItemIndex, state.firstVisibleItemScrollOffset, scroll.meanSize.value)
                                // Toward the newest row: the negative direction under reverseLayout.
                                if (withFrameNanos { scrollBy(-step) } == 0f) break
                            }
                        }
                    }
                }
            }
    }
}

/**
 * At a stream's end the final markdown layout lands late: re-pin after 220 ms (when following and
 * no drag is recent), then once more after 900 ms if the anchor moved. The end time is stamped
 * first, so the reflow can't arm the reader's intent meanwhile.
 */
@Composable
internal fun ChatStreamEndRepinEffect(scroll: ChatScrollController, streaming: Boolean) {
    LaunchedEffect(streaming) {
        if (streaming) return@LaunchedEffect
        scroll.lastStreamEndMs.value = now()
        delay(ChatScrollRules.STREAM_END_SETTLE_MS)
        val state = scroll.listState
        if (!ChatScrollRules.streamEndPinAllowed(scroll.away.value, state.isScrollInProgress, now(), scroll.lastDragEndMs.value)) return@LaunchedEffect
        scroll.scrollTo("stream-end/AT-BOTTOM-RE-PIN", 0)
        withFrameNanos { }
        delay(ChatScrollRules.STREAM_END_VERIFY_MS)
        if (ChatScrollRules.lateRepinNeeded(scroll.away.value, state.isScrollInProgress, state.firstVisibleItemIndex, now(), scroll.lastDragEndMs.value)) {
            scroll.scrollTo("stream-end/LATE-REPIN", 0)
        }
    }
}

/** Any change in the bottom row's or the visible rows' height may leave row 0 below the viewport. */
@Composable
internal fun ChatLayoutPinSafetyNetEffect(scroll: ChatScrollController) {
    LaunchedEffect(scroll.listState) {
        val state = scroll.listState
        snapshotFlow {
            val info = state.layoutInfo
            Triple(info.visibleItemsInfo.firstOrNull { it.index == 0 }?.size ?: -1, info.visibleItemsInfo.sumOf { it.size }, info.viewportEndOffset)
        }.distinctUntilChanged().collectLatest {
            val bottomOffset = state.layoutInfo.visibleItemsInfo.firstOrNull { it.index == 0 }?.offset
            if (!ChatScrollRules.bottomRowDrifted(scroll.away.value, state.isScrollInProgress, scroll.nearBottom.value, bottomOffset)) return@collectLatest
            scroll.scrollTo("LAYOUT-DRIFT-SNAP", 0)
            val after = state.layoutInfo.visibleItemsInfo.firstOrNull { it.index == 0 }
            if (after != null && after.offset < 0) scroll.scrollBy("LAYOUT-DRIFT-CLIP", after.offset.toFloat())
        }
    }
}

/** When a drag or fling settles: re-pin while streaming; a fling that carried the list away re-arms. */
@Composable
internal fun ChatSettleAfterDragEffect(scroll: ChatScrollController, viewModel: ChatViewModel) {
    LaunchedEffect(scroll.listState) {
        snapshotFlow { scroll.listState.isScrollInProgress }.distinctUntilChanged().collect { scrolling ->
            if (scrolling) return@collect
            val ended = ChatScrollRules.onScrollEnded(scroll.away.value, scroll.nearBottom.value, viewModel.isStreaming.value)
            if (ended.repin) scroll.scrollTo("settle-after-interaction", 0)
            if (ended.away) scroll.away.value = true
        }
    }
}

/**
 * Leaving the bottom without a gesture (the up button's jumps, any scrollToItem) arms the intent so
 * the down button appears — except while a reply streams or its final reflow lands, when an
 * off-bottom reading is content growth.
 */
@Composable
internal fun ChatScrollAwayArmEffect(scroll: ChatScrollController, viewModel: ChatViewModel) {
    LaunchedEffect(scroll.listState) {
        snapshotFlow { scroll.nearBottom.value }.distinctUntilChanged().collect { near ->
            val firstIdx = scroll.listState.firstVisibleItemIndex
            when (val r = ChatScrollRules.onLeftBottom(near, scroll.away.value, viewModel.isStreaming.value, now(), scroll.lastStreamEndMs.value)) {
                ChatScrollRules.LeftBottom.Armed -> {
                    scroll.away.value = true
                    AppLogger.debug("ScrollFollow", "userScrolledAway ARMED inProgress=${scroll.listState.isScrollInProgress} firstIdx=$firstIdx streaming=${viewModel.isStreaming.value}")
                }
                is ChatScrollRules.LeftBottom.Suppressed -> AppLogger.debug("ScrollFollow", "arm SUPPRESSED (${r.reason}) firstIdx=$firstIdx")
                ChatScrollRules.LeftBottom.Unchanged -> Unit
            }
        }
    }
}

/** The bottom reserve changed (the tool bar came or went): keep the newest row clear of it. */
@Composable
internal fun ChatReserveChangedEffect(scroll: ChatScrollController, reserveKey: Any) {
    LaunchedEffect(reserveKey) {
        ChatScrollRules.reservePin(scroll.away.value, scroll.nearBottom.value, now(), scroll.lastUserAppendMs.value)?.let { scroll.scrollTo(it, 0) }
    }
}

/**
 * Pins once per new tool, typing or queued row at the bottom, after the flatten published it (the
 * send-path pins ran before the row existed; a queued bubble otherwise stays under the tool bar).
 */
@Composable
internal fun ChatTrailingRowPinEffect(scroll: ChatScrollController, rows: List<FlatChatItem>, viewModel: ChatViewModel) {
    LaunchedEffect(rows) {
        val source = ChatScrollRules.trailingPin(
            newest = rows.lastOrNull(),
            lastPinnedKey = scroll.lastTrailingPinKey.value,
            away = scroll.away.value,
            scrolling = scroll.listState.isScrollInProgress,
            nowMs = now(),
            lastDragEndMs = scroll.lastDragEndMs.value,
            lastUserAppendMs = scroll.lastUserAppendMs.value,
            streaming = viewModel.isStreaming.value,
        ) ?: return@LaunchedEffect
        scroll.lastTrailingPinKey.value = rows.last().key
        scroll.scrollTo(source, 0)
    }
}

/**
 * Builds the list's rows off the main thread ([FlattenPlan]): the frozen prefix once per message
 * list, the live suffix per streaming tick (sampled at 80 ms), and on cold builds parses the newest
 * markdown fragments in parallel so the first frame composes from the cache.
 */
@Composable
internal fun ChatFlatItemsRebuildEffect(
    flatItemsState: MutableState<List<FlatChatItem>>,
    lastColdPrewarmMsState: MutableState<Long>,
    prewarmMarkdown: (List<String>) -> Unit,
    sessionId: String,
    viewModel: ChatViewModel,
) {
    val messages by viewModel.uiMessages.collectAsState()
    LaunchedEffect(messages, sessionId) {
        var frozen: List<FlatChatItem> = emptyList()
        var frozenKeys: Set<String> = emptySet()
        var frozenEnd = -1
        var turnOpen = false
        try {
            combine(flowOf(messages), viewModel.streamingById) { msgs, stream -> msgs to stream }
                .conflate()
                .sample(FlattenPlan.SAMPLE_MS)
                .collect { (msgs, stream) ->
                    val tickStart = System.nanoTime()
                    if (stream.isNotEmpty() && !turnOpen) {
                        turnOpen = true
                        StreamPerfMonitor.turnStart(sessionId)
                    }
                    val end = FlattenPlan.frozenEnd(msgs, stream)
                    val reused = end == frozenEnd
                    if (!reused) {
                        val wasEmpty = flatItemsState.value.isEmpty()
                        if (wasEmpty && stream.isEmpty()) PerfLongCtx.step(sessionId, "buildFlatChatItems.start", "msgCount=${msgs.size}")
                        val buildStart = System.nanoTime()
                        // A copy, not a subList view: building off-main while the list is replaced threw CME.
                        val rows = withContext(Dispatchers.Default) { buildFlatChatItems(msgs.take(end), sessionId) }
                        val buildMs = (System.nanoTime() - buildStart) / 1_000_000
                        frozen = rows
                        frozenKeys = rows.mapTo(HashSet()) { it.key }
                        frozenEnd = end
                        if (stream.isEmpty() && rows.isNotEmpty()) launchPrewarm(rows, sessionId, prewarmMarkdown, lastColdPrewarmMsState)
                        for (step in FlattenPlan.perfSteps(wasEmpty, stream.isEmpty(), buildMs, rows.size)) {
                            val detail = if (step == FlattenPlan.PerfStep.HIGH_ROW_COUNT) {
                                "rowCount=${rows.size} threshold=${FlattenPlan.HIGH_ROW_COUNT} msgCount=${msgs.size}"
                            } else {
                                "msgCount=${msgs.size} rowCount=${rows.size} buildMs=$buildMs"
                            }
                            PerfLongCtx.step(sessionId, step.label, detail)
                        }
                    }
                    // The live suffix, built against the full merged list so look-backs cross the boundary.
                    val live = if (end >= msgs.size) emptyList() else withContext(Dispatchers.Default) {
                        buildFlatChatItems(mergeStreamingOverlay(msgs, stream), null, fromIndex = end, seedKeys = frozenKeys)
                    }
                    flatItemsState.value = if (live.isEmpty()) frozen else frozen + live
                    StreamPerfMonitor.tick(flattenNanos = System.nanoTime() - tickStart, frozenReused = reused, frozenRows = frozen.size, liveRows = live.size)
                    if (stream.isEmpty() && turnOpen) {
                        turnOpen = false
                        StreamPerfMonitor.turnEnd()
                    }
                }
        } finally {
            // Cancelled mid-turn (the turn-end publish restarts this effect): close the perf turn.
            if (turnOpen) StreamPerfMonitor.turnEnd()
        }
    }
}

private fun kotlinx.coroutines.CoroutineScope.launchPrewarm(
    rows: List<FlatChatItem>,
    sessionId: String,
    prewarm: (List<String>) -> Unit,
    lastMs: MutableState<Long>,
) {
    val fragments = FlattenPlan.prewarm(rows)
    if (fragments.isEmpty()) return
    launch(Dispatchers.Default) {
        val start = System.nanoTime()
        prewarm(fragments)
        val ms = (System.nanoTime() - start) / 1_000_000
        lastMs.value = ms
        PerfLongCtx.step(sessionId, "coldPrewarm.done", "rows=${fragments.size} chars=${fragments.sumOf { it.length }} prewarmMs=$ms")
    }
}

/**
 * Drains a share buffered by ShareCoordinator into this chat: on the first composition after a cold
 * start (the version is already non-zero) and whenever a warm share bumps it.
 */
@Composable
internal fun ChatShareBufferIntakeEffect(sessionId: String, viewModel: ChatViewModel, notes: SenkoPassingNoteState) {
    val context = LocalContext.current
    val version by ShareCoordinator.bufferVersion.collectAsState()
    LaunchedEffect(version) {
        if (version == 0) return@LaunchedEffect
        // The session id is for the log only; the buffer goes to whichever chat drains it.
        val pending = ShareCoordinator.consumeBuffer(context, diagSessionId = sessionId, onExpired = {
            notes.show(context.getString(R.string.share_expired_toast), Icons.Outlined.ErrorOutline, SenkoMotion.TOAST_LONG.toLong())
        }) ?: return@LaunchedEffect
        AppLogger.info("ChatScreen", "[Share] injecting ${pending.items.size} item(s) into chat session=$sessionId")
        val staged = SharedShareStore.sharedFileDirectory(context)
        val items = pending.items.map { item ->
            when (item.kind) {
                PendingShare.Item.Kind.INLINE_TEXT -> DraftIntake.Shared.Text(item.value)
                PendingShare.Item.Kind.ATTACHMENT -> DraftIntake.Shared.File(item.value)
            }
        }
        // Folded from the VM's live text, not a composition snapshot that misses earlier items.
        ShareIntake.take(viewModel.inputText.value, items, object : ShareIntakeEffects {
            override fun setInput(text: String) = viewModel.setInputText(text)
            override fun addStagedFile(name: String) { viewModel.addAttachmentFromStagedShare(File(staged, name)) }
            override fun markInjected() {
                val draft = viewModel.inputText.value
                AppLogger.info(
                    "XSessionDiag",
                    "[XSessionDiag] share/injected: session=${sessionId.take(8)} items=${pending.items.size} draftLen=${draft.length} " +
                        "draftHead=\"${draft.take(200).replace("\n", "\\n")}\"",
                )
                viewModel.markShareInjected()
            }
            override fun cleanStagedFiles() = SharedShareStore.cleanSharedFiles(context)
        })
    }
}
