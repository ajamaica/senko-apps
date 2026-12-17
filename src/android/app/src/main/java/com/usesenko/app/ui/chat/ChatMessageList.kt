package com.usesenko.app.ui.chat

import com.usesenko.app.ui.report.ContentReportDraft
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.EnterTransition
import androidx.compose.animation.ExitTransition
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.wrapContentWidth
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.ContentCopy
import com.usesenko.app.ui.components.LocalSenkoPassingNotes
import com.usesenko.app.ui.components.SenkoBanner
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.VerticalAlignTop
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.onPlaced
import androidx.compose.ui.layout.positionInWindow
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.LocalTextToolbar
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.diagnostics.CONTENT_DIAG_MIN_CHARS
import com.usesenko.app.diagnostics.ContentDiag
import com.usesenko.app.diagnostics.HangDetector
import com.usesenko.app.diagnostics.PerfLongCtx
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.ui.chat.screen.ChatRows
import com.usesenko.app.ui.chat.screen.ComposerChromeRules
import com.usesenko.app.ui.chat.screen.FloatingTools
import com.usesenko.app.ui.chat.screen.ScrollButtons
import com.usesenko.app.ui.sandbox.FileItem
import com.usesenko.app.ui.theme.ChatColors
import com.usesenko.app.ui.theme.LocalReduceMotion
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoMotion
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import java.util.concurrent.atomic.AtomicBoolean

/** What the conversation's rows can ask the screen to do. */
internal class ChatListActions(
    /** A shell tool's "open in terminal"; null hides it (an editor's panel has no terminal). */
    val onOpenTerminalWithCommand: ((String) -> Unit)?,
    val onPreviewAttachment: (FileItem) -> Unit,
    /** False hides a user message's Delete From Here (its confirmation is the chat screen's). */
    val canDeleteFromHere: Boolean = true,
)

/**
 * The conversation: the reverse-layout list of rows (newest at the bottom) with SenkoTextKit
 * selection over it, the floating tool bar, the tool sheet and the two scroll buttons. The rows'
 * order, keys, dimming and actions come from [ChatRows]; following the reply is [ChatScrollController].
 */
@Composable
internal fun BoxScope.ChatMessageList(
    sessionId: String,
    viewModel: ChatViewModel,
    ui: ChatScreenUi,
    scroll: ChatScrollController,
    chrome: ScreenChrome,
    toolBlocks: List<AssistantBlock>,
    dockedTools: Boolean,
    actions: ChatListActions,
) {
    val context = LocalContext.current
    val keyboard = LocalSoftwareKeyboardController.current
    val focus = LocalFocusManager.current
    val scope = rememberCoroutineScope()
    val messages by viewModel.uiMessages.collectAsState()
    val streaming by viewModel.isStreaming.collectAsState()
    val streamingById by viewModel.streamingById.collectAsState()

    // An attached host can hold the running bar back (Code, while an approval waits); no other chat does.
    val runningBarHidden = (viewModel.editorHost as? com.usesenko.app.ui.editor.host.EditorToolCards)?.hidesRunningBar() == true
    // The list keeps the floating tool bar's height clear below the newest row while it shows.
    val reserveDp = if (runningBarHidden) 0.dp
    else FloatingTools.bottomReserveDp(remember(messages, streamingById, streaming) { FloatingTools.present(messages, streamingById, streaming) }).dp
    ChatReserveChangedEffect(scroll, reserveDp)

    // A host that draws its own tool cards (Code) can ask for the newest row (its banner's Review); no other chat does.
    (viewModel.editorHost as? com.usesenko.app.ui.editor.host.EditorToolCards)?.let { cards ->
        val asked = cards.scrollToLatestRequests
        LaunchedEffect(asked) { if (asked > 0) scroll.scrollTo("EDITOR-CARD", 0) }
    }
    val rowsState = remember(sessionId) { mutableStateOf<List<FlatChatItem>>(emptyList()) }
    val rows by rowsState
    val prewarm = rememberMarkdownPrewarmer()
    val coldPrewarmMs = remember(sessionId) { mutableStateOf(-1L) }
    ChatFlatItemsRebuildEffect(rowsState, coldPrewarmMs, prewarm, sessionId, viewModel)
    ChatTrailingRowPinEffect(scroll, rows, viewModel)
    val compacted = remember(messages) { ChatRows.compactedIds(messages) }
    val compactProgress by viewModel.compactProgress.collectAsState()
    val canResume by viewModel.canResume.collectAsState()
    val error by viewModel.error.collectAsState()
    val hasOlder by viewModel.hasOlderMessages.collectAsState()
    val coldOpen = remember(sessionId) { ColdOpenLog() }

    val selection = remember { SelectionController() }
    val bounds = remember { MessageBoundsRegistry() }
    // Screen-scoped "Read Aloud" for selections, bound to a TTS engine on first use.
    val reader = remember(sessionId) { LazyReadAloudPlayer(context, sessionId) }
    DisposableEffect(reader) { onDispose { reader.shutdown() } }
    // A reply read aloud yields once the next reply starts producing text.
    LaunchedEffect(viewModel, reader) { viewModel.stopStaleReadAloud.collect { reader.stop() } }
    val addToInput: (String) -> Unit = { snippet ->
        viewModel.appendToInputText(snippet)
        ui.focusComposer()
        keyboard?.show()
    }
    val notes = LocalSenkoPassingNotes.current
    val toolbar = remember(context, bounds, viewModel, ui.focusRequester, keyboard, selection, reader, notes) {
        SenkoMarkdownTextToolbar(
            context = context,
            registry = bounds,
            onAddToInput = addToInput,
            onReadAloud = { reader.speak(it) },
            onReadFromStart = { reader.speak(it) },
            isStreamingNow = { viewModel.isStreaming.value },
            selectionController = selection,
            notes = notes,
        )
    }
    // Rows are about to be cut or replaced: drop the toolbar and focus first, or the selection
    // manager's pending update reads stale coordinates and crashes.
    val safeMutate: (() -> Unit) -> Unit = { block ->
        toolbar.hide()
        focus.clearFocus()
        block()
    }
    val slashOpen by viewModel.showSlashMenu.collectAsState()
    val mentionOpen by viewModel.showMentionMenu.collectAsState()
    BackHandler(enabled = slashOpen || mentionOpen) { ComposerChromeRules.dismissMenus(slashOpen, mentionOpen, chrome) }

    CompositionLocalProvider(
        LocalMessageBoundsRegistry provides bounds,
        LocalTextToolbar provides toolbar,
        LocalSenkoSelectionController provides selection,
    ) {
        var listCoords by remember { mutableStateOf<LayoutCoordinates?>(null) }
        // New rows at the end fade in and rise slightly; rows present when the chat opened, older pages
        // and rows scrolling back into view do not.
        val reduceMotion = LocalReduceMotion.current
        val seenRows = remember(sessionId) { mutableSetOf<Any>() }
        var rowsPrimed by remember(sessionId) { mutableStateOf(false) }
        LaunchedEffect(sessionId, rows) {
            if (!rowsPrimed) { rows.forEach { seenRows.add(it.key) }; rowsPrimed = true }
        }
        val firstLayoutLogged = remember(sessionId) { AtomicBoolean(false) }
        Box {
            AlwaysStretchOverscrollBox { overscroll ->
                LazyColumn(
                    state = scroll.listState,
                    reverseLayout = true,
                    // Under reverseLayout the top padding is the visual top (just under the bar).
                    contentPadding = PaddingValues(top = 4.dp, bottom = if (reserveDp == 0.dp) 12.dp else reserveDp),
                    modifier = Modifier
                        .fillMaxWidth()
                        // One reading measure on wide windows, centred.
                        .wrapContentWidth(Alignment.CenterHorizontally)
                        .widthIn(max = CHAT_MAX_CONTENT_WIDTH)
                        .padding(horizontal = 16.dp)
                        .onGloballyPositioned { coords ->
                            listCoords = coords
                            if (firstLayoutLogged.compareAndSet(false, true)) {
                                val info = scroll.listState.layoutInfo
                                PerfLongCtx.step(
                                    sessionId,
                                    "lazyColumn.firstLayout",
                                    "totalItems=${info.totalItemsCount} visibleItems=${info.visibleItemsInfo.size} " +
                                        "viewport=${info.viewportSize.width}x${info.viewportSize.height}",
                                )
                            }
                        }
                        .senkoTextKitSelectionGesture(
                            controller = selection,
                            listState = scroll.listState,
                            rootCoordinates = { listCoords },
                            reverseLayout = true,
                        )
                        // A touch on the transcript closes an open "/" or "@" menu; the touch itself
                        // still scrolls or long-presses (never consumed).
                        .pointerInput(slashOpen, mentionOpen) {
                            if (!slashOpen && !mentionOpen) return@pointerInput
                            awaitEachGesture {
                                awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
                                ComposerChromeRules.dismissMenus(slashOpen, mentionOpen, chrome)
                            }
                        },
                    // Bottom-anchored so a just-inserted row lands in view, not behind the composer.
                    verticalArrangement = Arrangement.spacedBy(2.dp, Alignment.Bottom),
                    overscrollEffect = overscroll,
                ) {
                    compactProgress?.let { progress ->
                        item(key = ChatRows.COMPACT_PROGRESS_KEY, contentType = "compact_progress") {
                            CompactProgressIndicator(progress = progress, onCancel = { viewModel.cancelCompact() })
                        }
                    }
                    if (ChatRows.resumeBannerShown(canResume, streaming, error, messages)) {
                        item(key = ChatRows.RESUME_BANNER_KEY, contentType = "resume_banner") {
                            ResumeBanner(onResume = {
                                viewModel.resume()
                                scroll.followNewTurn(scope, "RESUME-BANNER")
                            })
                        }
                    }
                    items(items = rows.asReversed(), key = { it.key }, contentType = { it.contentType }) { item ->
                        val entering = remember(item.key) {
                            rowsPrimed && !reduceMotion && seenRows.add(item.key) && rows.indexOf(item) >= rows.size - 3
                        }
                        RowEntrance(entering) {
                            RowFrame(item, rows, messages, compacted, sessionId, coldPrewarmMs, coldOpen) {
                                ChatRow(item, viewModel, ui, scroll, scope, selection, safeMutate, streaming, canResume, actions)
                            }
                        }
                    }
                    if (hasOlder) item(key = ChatRows.LOAD_OLDER_KEY, contentType = "load_older") { LoadOlderRow(viewModel) }
                }
            }
            // Keeps a drag-selection growing while the finger rests in the auto-scroll edge.
            SelectionDragTracker(controller = selection, listState = scroll.listState, listRootCoordinates = { listCoords }, reverseLayout = true)
            SenkoMarkdownTextToolbarHost(toolbar)
            SenkoSelectionToolbarHost(
                controller = selection,
                // The menu stays inside the list's window rect (never over the bar or the composer).
                contentViewportBounds = {
                    listCoords?.takeIf { it.isAttached }?.let { c ->
                        val o = c.positionInWindow()
                        Rect(o.x, o.y, o.x + c.size.width, o.y + c.size.height)
                    }
                },
                actions = SelectionToolbarActions(
                    // The controller's own cache survives the endpoints scrolling off screen.
                    resolveSelectionMarkdown = { selection.selectionMessageMarkdown() },
                    onAddToInput = addToInput,
                    onReadAloud = { reader.speak(it) },
                    // Reading a reply from its start waits until it finished arriving (iOS parity).
                    onReadFromStart = if (streaming) null else { text -> reader.speak(text) },
                    reportTarget = {
                        selection.singleMessageId()?.let { id -> ContentReportTargets.text(messages.firstOrNull { it.id == id }) }
                    },
                    onReport = { content ->
                        ui.contentReport.value = ContentReportDraft(ContentReportDraft.Kind.TEXT, content = content, model = viewModel.modelName.value)
                    },
                ),
            )
            SenkoSelectionHandlesHost(controller = selection, listState = scroll.listState, reverseLayout = true)
        }
    }
    val hasMessages = messages.isNotEmpty()
    if (!runningBarHidden && FloatingTools.barShown(streaming, toolBlocks.size)) {
        Box(
            modifier = Modifier
                .align(Alignment.BottomCenter)
                // widthIn before fillMaxWidth: the cap narrows the constraint the fill then fills.
                .widthIn(max = CHAT_MAX_CONTENT_WIDTH)
                .fillMaxWidth()
                .padding(horizontal = 12.dp)
                .padding(bottom = 6.dp)
                .testTag("chat.tools.running"),
        ) {
            FloatingToolStatusBar(
                toolBlocks = toolBlocks,
                onStop = { viewModel.cancelStream() },
                onOpenTerminalWithCommand = actions.onOpenTerminalWithCommand ?: {},
                onOpenDetail = { viewModel.openToolDetail(it) },
            )
        }
    }
    ToolSheetHost(viewModel, toolBlocks, dockedTools, actions)
    ScrollButtonsOverlay(ui, scroll, scope, messages, hasMessages, hasToolBlocks = toolBlocks.isNotEmpty())
}

/** The cold-open summary is logged once per session open, at the first placement of its newest row. */
private class ColdOpenLog {
    var logged = false
    val mountedAt = System.currentTimeMillis()
}

/** The row above the oldest loaded message that pages in the earlier ones. */
@Composable
private fun LoadOlderRow(viewModel: ChatViewModel) {
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .padding(vertical = 12.dp)
            // style: exception (Chat content: the Load older row at the top of the conversation)
            .clip(RoundedCornerShape(16.dp))
            .clickable { viewModel.loadOlderMessages() }
            .padding(vertical = 8.dp, horizontal = 12.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text = stringResource(R.string.chat_load_older_messages),
            style = MaterialTheme.typography.bodySmall,
            color = ChatColors.secondaryText,
        )
    }
}

/**
 * A row's frame: its dimming for compacted history, and the performance markers for the newest
 * row (first composition and placement, the one-shot cold-open summary) and for huge rows.
 */
@Composable
private fun RowFrame(
    item: FlatChatItem,
    rows: List<FlatChatItem>,
    messages: List<ChatMessage>,
    compacted: Set<String>,
    sessionId: String,
    coldPrewarmMs: MutableState<Long>,
    coldOpen: ColdOpenLog,
    content: @Composable () -> Unit,
) {
    val context = LocalContext.current
    val newest = item == rows.lastOrNull()
    if (newest) SideEffect { PerfLongCtx.step(sessionId, "lazyColumn.firstItem.compose") }
    PerfLongCtx.maybeReportRowComposed(sessionId, item::class.java.simpleName)
    val length = remember(item.key) { ChatRows.hangDiagLength(item) }
    if (length >= ChatRows.HANG_DIAG_CHARS) {
        SideEffect { println("[T-HANG-DIAG] LAUNCH-RENDER key=${item.key} type=${item::class.java.simpleName} len=$length") }
        DisposableEffect(item.key) { onDispose { println("[T-HANG-DIAG] FINISH-RENDER key=${item.key} (composed → disposed)") } }
    }
    val placed = if (!newest) Modifier else Modifier.onPlaced {
        PerfLongCtx.step(sessionId, "lazyColumn.firstItem.placed", "size=${it.size.width}x${it.size.height}")
        if (!coldOpen.logged) {
            coldOpen.logged = true
            logColdOpen(context, sessionId, messages, rows.size, coldPrewarmMs.value, coldOpen.mountedAt)
        }
    }
    Box(Modifier.alpha(ChatRows.alpha(item, compacted)).then(placed)) { content() }
}

/** One quotable line per session open, plus a structural fingerprint of each very large message. */
private fun logColdOpen(context: Context, sessionId: String, messages: List<ChatMessage>, rowCount: Int, prewarmMs: Long, mountedAt: Long) {
    AppLogger.info(
        "JankDiag",
        "[JankDiag] coldOpen summary session=$sessionId msgs=${messages.size} rows=$rowCount " +
            "totalChars=${messages.sumOf { it.content.length }} maxChars=${messages.maxOfOrNull { it.content.length } ?: 0} prewarmMs=$prewarmMs " +
            "sinceMountMs=${System.currentTimeMillis() - mountedAt} hangCount=${HangDetector.currentHangCount(context)}",
    )
    messages.forEachIndexed { idx, m ->
        if (m.content.length >= CONTENT_DIAG_MIN_CHARS) {
            AppLogger.info("Perf", "[Perf][ContentDiag] session=$sessionId msgIdx=$idx role=${m.role} streaming=${m.isStreaming} ${ContentDiag.summarize(m.content).asLogFields()}")
        }
    }
}

private fun copyToClipboard(context: Context, label: String, text: String) {
    (context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager).setPrimaryClip(ClipData.newPlainText(label, text))
}

/** One row of the conversation, wired to the ViewModel. */
@Composable
private fun ChatRow(
    item: FlatChatItem,
    viewModel: ChatViewModel,
    ui: ChatScreenUi,
    scroll: ChatScrollController,
    scope: CoroutineScope,
    selection: SelectionController,
    safeMutate: (() -> Unit) -> Unit,
    streaming: Boolean,
    canResume: Boolean,
    actions: ChatListActions,
) {
    val context = LocalContext.current
    fun pinThen(source: String, change: () -> Unit) {
        scope.launch { scroll.scrollTo(source, 0) }
        safeMutate(change)
    }
    when (item) {
        // User bubbles keep their own long-press menu instead of text selection (iOS).
        is FlatChatItem.UserBubble -> {
            val message = item.message
            val offered = ChatRows.userActions(streaming, message.isQueued)
            UserMessageBubble(
                message = message,
                precededByUser = item.precededByUser,
                onCopy = { copyToClipboard(context, "message", message.content) },
                onRetry = if (ChatRows.UserAction.RETRY in offered) ({ pinThen("RETRY-FROM-MSG") { viewModel.retryFromMessage(message.id) } }) else null,
                // No undo: it asks first, with how many messages go.
                onDeleteFromHere = if (actions.canDeleteFromHere && ChatRows.UserAction.DELETE_FROM_HERE in offered) ({ ui.deleteFromHereTarget = message.id }) else null,
                onEdit = if (ChatRows.UserAction.EDIT in offered) ({
                    viewModel.editMessage(message.id)?.let { prefill ->
                        viewModel.setInputText(prefill)
                        scope.launch { scroll.scrollTo("EDIT-MSG", 0) }
                        ui.focusRequester.requestFocus()
                    }
                }) else null,
                onWithdraw = if (ChatRows.UserAction.WITHDRAW in offered) ({ safeMutate { viewModel.withdrawQueuedMessage(message.id) } }) else null,
                onPreviewFile = { uri, name ->
                    val file = uri.path?.let { java.io.File(it) }
                    if (file != null && file.exists()) actions.onPreviewAttachment(file.asPreviewItem(name))
                },
            )
        }
        is FlatChatItem.AssistantHeader -> AssistantHeader()
        is FlatChatItem.AssistantText -> MarkdownRow(item.messageId, "text:${item.block.id}", item.messageMarkdown, item.block.content, item.isStreaming, "text:${item.messageId}:${item.block.id}", selection) {
            StreamingMarkdownText(content = item.block.content, isStreaming = item.isStreaming, shardId = TextShardId(item.messageId, "text:${item.block.id}"))
        }
        is FlatChatItem.AssistantMarkdownBlock -> {
            val slot = "mdblock:${item.parentBlockId}:${item.blockIndex}"
            MarkdownRow(item.messageId, slot, item.messageMarkdown, item.rawText, item.isStreaming, "mdblock:${item.messageId}:${item.parentBlockId}:${item.blockIndex}", selection) {
                MarkdownBlock(rawText = item.rawText, isStreaming = item.isStreaming, shardId = TextShardId(item.messageId, slot))
            }
        }
        is FlatChatItem.AssistantThinking -> {
            // Reasoning a forced-reasoning model streams with thinking off stays hidden.
            val level = item.messageThinkingLevel ?: viewModel.thinkingLevel.collectAsState().value
            if (ChatRows.thinkingShown(item.messageThinkingLevel, level)) {
                // The reply's last block of any kind: a following text or tool collapses it at once.
                ThinkingBlock(block = item.block, isStreaming = ChatRows.thinkingStreams(item.isLastBlockOverall, item.messageIsStreaming), isLast = item.isLast)
            }
        }
        is FlatChatItem.AssistantToolUse -> {
            // An attached host that draws its own tool cards (Code) is asked first; any other chat, or no card: the pill.
            val cards = viewModel.editorHost as? com.usesenko.app.ui.editor.host.EditorToolCards
            if (cards != null && ToolRowCard(cards, item, viewModel)) return
            val offered = ChatRows.toolActions(item.isLastCancelled, streaming, canResume)
            val notes = LocalSenkoPassingNotes.current
            ToolCallPill(
                block = item.block,
                allToolBlocks = item.allToolBlocks,
                onRetry = if (ChatRows.ToolAction.RETRY in offered) ({ safeMutate { viewModel.retryLast() } }) else null,
                // Shown only while the call runs; stops the whole turn.
                onStop = { viewModel.cancelStream() },
                onOpenTerminalWithCommand = actions.onOpenTerminalWithCommand ?: {},
                onOpenDetail = { viewModel.openToolDetail(it) },
                // Cuts at this tool call: the blocks before it stay, it and everything after go.
                onRerunFromHere = if (ChatRows.ToolAction.RERUN in offered) ({ pinThen("RERUN-FROM-TOOL") { viewModel.rerunFromToolBlock(item.messageId, item.block.id) } }) else null,
                onCopyDetails = {
                    copyToClipboard(context, "tool", formatToolDetailsForClipboard(item.block))
                    notes.show(context.getString(R.string.tool_longpress_copied_toast), Icons.Outlined.ContentCopy)
                },
            )
        }
        is FlatChatItem.AssistantInfo -> FallbackInfoBlock(
            block = item.block,
            onRevert = if (ChatRows.infoRevertible(item.block.toolName)) ({ viewModel.revertCompact() }) else null,
        )
        is FlatChatItem.AssistantTyping -> TypingIndicator()
        is FlatChatItem.AssistantError -> Box(Modifier.fillMaxWidth().copiesOnLongPress(item.error)) {
            SenkoBanner(item.error, { FailedTurnIcon() }, FAILED_TURN_TAG, wrapLines = 3) {
                RetryTurnAction { pinThen("INLINE-RETRY-LAST") { viewModel.retryLast() } }
            }
        }
        is FlatChatItem.AssistantLegacyContent -> MarkdownRow(item.messageId, "legacy", item.messageMarkdown, item.content, item.isStreaming, "legacy:${item.messageId}", selection) {
            StreamingMarkdownText(content = item.content, isStreaming = item.isStreaming, shardId = TextShardId(item.messageId, "legacy"))
        }
    }
}

/**
 * The attached host's card for a tool row, if it draws one: the row is named by its tool-use id, its tool name and its
 * rank among the conversation's rows with both (the live reply's rows included), so a provider that reuses ids finds
 * each row's own call. True when the host drew a card.
 */
@Composable
private fun ToolRowCard(cards: com.usesenko.app.ui.editor.host.EditorToolCards, item: FlatChatItem.AssistantToolUse, viewModel: ChatViewModel): Boolean {
    val messages by viewModel.uiMessages.collectAsState()
    val live by viewModel.streamingById.collectAsState()
    val rank = remember(messages, live, item.messageId, item.block.id, item.block.toolName) {
        val rows = messages.filter { it.role == "assistant" }.flatMap { message ->
            (live[message.id]?.toolBlocks ?: message.toolBlocks).filter { it.kind == "tool_use" }
                .map { com.usesenko.app.ui.editor.host.EditorToolCardRank.Row(message.id, it.id, it.toolName) }
        }
        com.usesenko.app.ui.editor.host.EditorToolCardRank.of(
            com.usesenko.app.ui.editor.host.EditorToolCardRank.Row(item.messageId, item.block.id, item.block.toolName), rows)
    }
    return cards.Card(item.block.id, item.block.toolName, rank)
}

/**
 * Reply text: bounds-tracked for Copy Markdown, oversized frozen text collapsed before it reaches
 * the parser, and the reply's whole markdown handed to the selection controller.
 */
@Composable
private fun MarkdownRow(
    messageId: String,
    slot: String,
    markdown: String,
    content: String,
    streaming: Boolean,
    guardKey: String,
    selection: SelectionController,
    body: @Composable () -> Unit,
) {
    BoundsTrackedBlock(messageId = messageId, slotKey = slot, markdown = markdown) {
        LargeContentGuard(content = content, isStreaming = streaming, stableKey = guardKey) {
            SideEffect { selection.rememberMessageMarkdown(messageId, markdown) }
            body()
        }
    }
}

/**
 * The tool sheet, hoisted out of the list so a pill scrolling away can't close it; it closes when
 * its block is gone. On a wide pane the screen docks it beside the chat instead.
 */
@Composable
private fun ToolSheetHost(viewModel: ChatViewModel, toolBlocks: List<AssistantBlock>, docked: Boolean, actions: ChatListActions) {
    val selectedId by viewModel.selectedToolDetailId.collectAsState()
    LaunchedEffect(selectedId, toolBlocks) {
        if (com.usesenko.app.ui.chat.screen.ChatScreenGates.toolDetailGone(selectedId, toolBlocks.map { it.id })) viewModel.closeToolDetail()
    }
    val selected = selectedId?.let { id -> toolBlocks.firstOrNull { it.id == id } } ?: return
    if (docked) return
    ToolDetailSheet(
        toolBlocks = toolBlocks,
        initialIndex = toolBlocks.indexOfFirst { it.id == selected.id }.coerceAtLeast(0),
        onDismiss = { viewModel.closeToolDetail() },
        onOpenTerminalWithCommand = actions.onOpenTerminalWithCommand,
        onOpenBrowserForUrl = { url ->
            viewModel.closeToolDetail()
            viewModel.openBrowserSheetForUrl(url)
        },
    )
}

/**
 * The up button (back one user turn) over the down button (to the newest), on the conversation
 * column's right edge and clear of the tool bar.
 */
@Composable
private fun BoxScope.ScrollButtonsOverlay(
    ui: ChatScreenUi,
    scroll: ChatScrollController,
    scope: CoroutineScope,
    messages: List<ChatMessage>,
    hasMessages: Boolean,
    hasToolBlocks: Boolean,
) {
    val endDp = with(LocalDensity.current) { ScrollButtons.endDp(ui.paneWidthPx.toDp().value) }.dp
    val enter = if (LocalReduceMotion.current) EnterTransition.None else SenkoMotion.fadeIn()
    AnimatedVisibility(
        visible = ScrollButtons.upShown(hasMessages, scroll.nearBottom.value),
        modifier = Modifier.align(Alignment.BottomEnd),
        enter = enter,
        exit = ExitTransition.None,
    ) {
        ScrollButton(
            icon = Icons.Default.VerticalAlignTop,
            label = stringResource(R.string.chat_scroll_to_previous_message),
            end = endDp,
            bottom = ScrollButtons.bottomDp(hasToolBlocks, up = true).dp,
        ) {
            scroll.away.value = true
            scope.launch { scroll.stepBackOneTurn(messages) }
        }
    }
    AnimatedVisibility(
        visible = ScrollButtons.downShown(scroll.away.value, scroll.overflows.value, hasMessages),
        modifier = Modifier.align(Alignment.BottomEnd),
        enter = enter,
        exit = ExitTransition.None,
    ) {
        ScrollButton(
            icon = Icons.Default.KeyboardArrowDown,
            label = stringResource(R.string.chat_scroll_to_bottom),
            end = endDp,
            bottom = ScrollButtons.bottomDp(hasToolBlocks, up = false).dp,
        ) { scroll.jumpToBottom(scope) }
    }
}

@Composable
// style: exception (Chat content: the conversation's scroll-to-bottom and back-one-turn buttons; ScrollButtons sets their size and stacking)
private fun ScrollButton(icon: ImageVector, label: String, end: androidx.compose.ui.unit.Dp, bottom: androidx.compose.ui.unit.Dp, onClick: () -> Unit) {
    // style: exception (Chat content: the conversation's scroll button, filled with the composer's own fill)
    FilledIconButton(
        onClick = onClick,
        modifier = Modifier
            .padding(end = end, bottom = bottom)
            .shadow(4.dp, CircleShape)
            .size(ScrollButtons.SIZE_DP.dp),
        colors = IconButtonDefaults.filledIconButtonColors(containerColor = ChatColors.inputBg, contentColor = ChatColors.primaryText),
    ) {
        Icon(imageVector = icon, contentDescription = label, modifier = Modifier.size(SenkoIconSize.control))
    }
}

/** A visual-only entrance (alpha and translation in the draw layer), so measured heights and scrolling are untouched. */
@Composable
private fun RowEntrance(entering: Boolean, content: @Composable () -> Unit) {
    if (!entering) { content(); return }
    val progress = remember { androidx.compose.animation.core.Animatable(0f) }
    LaunchedEffect(Unit) {
        progress.animateTo(1f, SenkoMotion.tween(SenkoMotion.EMPHASIZED))
    }
    val rise = with(androidx.compose.ui.platform.LocalDensity.current) { 8.dp.toPx() }
    Box(Modifier.graphicsLayer { alpha = progress.value; translationY = rise * (1f - progress.value) }) { content() }
}
