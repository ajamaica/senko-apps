package com.usesenko.app.ui.chat

import androidx.compose.material.icons.outlined.Check
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionButton
import android.widget.ScrollView
import android.widget.TextView
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.expandVertically
import androidx.compose.animation.shrinkVertically
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.*
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.*
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.usesenko.app.R
import com.usesenko.app.agent.SoulMetadata
import com.usesenko.app.agent.SoulStore
import com.usesenko.app.ui.chat.messages.*
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.settings.SoulIconGlyph
import com.usesenko.app.ui.settings.autoExpandThinkingEnabled
import com.usesenko.app.ui.theme.ChatColors
import com.usesenko.app.ui.theme.SenkoMotion
import com.usesenko.app.ui.components.SenkoBanner
import com.usesenko.app.ui.components.SenkoBannerAction
import com.usesenko.app.ui.direction.inReadingDirection
import com.usesenko.app.ui.theme.SenkoIconSize

/*
 * The assistant's side of the conversation: the identity header, the tool-call
 * pill, the "Deep Thinking" block and the inline error banner. The chat list
 * renders these row by row (ChatFlatItems); AssistantMessageView renders a whole
 * message at once. Decisions live in ui/chat/messages.
 */

/**
 * The assistant's name over its reply: the SOUL.md icon (emoji or image) or the
 * Senko mark, and its name. Shares SoulIconGlyph with the settings card so both
 * always render the icon the same way.
 */
@Composable
internal fun AssistantHeader() {
    val soul by SoulStore.cachedMetadata.collectAsState()
    // top 10 makes the gap after a user bubble read 16 dp (bubble 4 + list spacing 2 + 10).
    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(top = 10.dp, bottom = 2.dp)) {
        if (soul.icon.isEmpty()) {
            Icon(
                painterResource(R.drawable.senko_mark),
                contentDescription = null,
                modifier = Modifier.size(SenkoIconSize.inline),
                tint = MaterialTheme.colorScheme.primary,
            )
        } else {
            // style: exception (Chat content: the reply's own header row, the assistant's icon beside its name)
            SoulIconGlyph(icon = soul.icon, sizeDp = 18.dp, emojiSp = 15.sp)
        }
        Spacer(Modifier.width(6.dp))
        Label(
            soul.name.ifBlank { SoulMetadata.DEFAULT.name },
            16f,
            MaterialTheme.colorScheme.onSurface,
            weight = FontWeight.SemiBold,
        )
    }
}

/**
 * A whole assistant message in one composable, blocks in the order they
 * streamed (the chat list itself uses the per-row flat items instead).
 */
@Composable
internal fun AssistantMessageView(message: ChatMessage, onRetry: (() -> Unit)? = null) {
    val calls = AssistantMessagePlan.toolCalls(message)
    Column(Modifier.fillMaxWidth().padding(vertical = 2.dp)) {
        AssistantHeader()
        for (row in AssistantMessagePlan.rows(message)) {
            when (row) {
                is AssistantRow.Thinking -> ThinkingBlock(row.block, isStreaming = row.streaming, isLast = row.isLast)
                is AssistantRow.Info -> FallbackInfoBlock(row.block)
                is AssistantRow.Text -> GuardedMarkdown(row.block.content, row.streaming, "legacy-text:${message.id}:${row.block.id}")
                is AssistantRow.Tool -> ToolCallPill(row.block, allToolBlocks = calls)
                AssistantRow.Typing -> TypingIndicator()
                is AssistantRow.Legacy -> GuardedMarkdown(row.content, row.streaming, "legacy-fallback:${message.id}")
                is AssistantRow.Error -> Box(Modifier.fillMaxWidth().copiesOnLongPress(row.message)) {
                    SenkoBanner(row.message, { FailedTurnIcon() }, FAILED_TURN_TAG, wrapLines = 3) { onRetry?.let { RetryTurnAction(it) } }
                }
            }
        }
    }
}

@Composable
private fun GuardedMarkdown(content: String, streaming: Boolean, key: String) {
    LargeContentGuard(content = content, isStreaming = streaming, stableKey = key) {
        StreamingMarkdownText(content = content, isStreaming = streaming)
    }
}

/**
 * Reports where a chat row is on screen (window coordinates) to
 * [LocalMessageBoundsRegistry], so the selection toolbar can tell which
 * message a selection belongs to. [slotKey] tells apart several rows of one
 * message; the entry is removed when the row leaves the composition.
 */
@Composable
internal fun BoundsTrackedBlock(messageId: String, slotKey: String, markdown: String, content: @Composable () -> Unit) {
    val registry by rememberUpdatedState(LocalMessageBoundsRegistry.current)
    Box(Modifier.onGloballyPositioned { registry?.put(messageId, slotKey, it.boundsInWindow(), markdown) }) {
        content()
    }
    DisposableEffect(messageId, slotKey) {
        onDispose { registry?.remove(messageId, slotKey) }
    }
}

/*
 * A failed turn's message, shown under the reply (and in the editors' panel), is a [SenkoBanner]:
 * `Box(Modifier.fillMaxWidth().copiesOnLongPress(error)) { SenkoBanner(error, { FailedTurnIcon() }, FAILED_TURN_TAG,
 * wrapLines = 3) { onRetry?.let { RetryTurnAction(it) } } }`. Long-press copies the full error text; Retry re-runs the turn.
 */

/** The failed-turn banner's test tag. */
internal const val FAILED_TURN_TAG = "chat.error"

/** The failed-turn banner's glyph, read as "failed". */
@Composable
internal fun FailedTurnIcon() {
    Icon(Icons.Default.Error, contentDescription = stringResource(R.string.overlay_completion_failed))
}

/** The failed-turn banner's Retry. */
@Composable
internal fun RetryTurnAction(onRetry: () -> Unit) {
    SenkoBannerAction(stringResource(R.string.chat_longpress_retry), Icons.Default.Refresh, enabled = true, tag = "$FAILED_TURN_TAG.retry",
        onClick = onRetry)
}

/** Long-press copies [text] (a failed turn's full error). */
@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun Modifier.copiesOnLongPress(text: String): Modifier {
    val clipboard = LocalClipboardManager.current
    return combinedClickable(onClick = {}, onLongClick = { clipboard.setText(AnnotatedString(text)) })
}

/** The clipboard text of a tool call for "Copy details" (see [ToolClipboardText]). */
internal fun formatToolDetailsForClipboard(block: AssistantBlock): String = ToolClipboardText.of(block)

/** The palette colour behind a status tint; [accent] is the tool's own glyph colour. */
@Composable
@ReadOnlyComposable
internal fun toolStatusColor(tint: ToolStatusLook.Tint, accent: Color): Color = when (tint) {
    ToolStatusLook.Tint.ERROR -> ToolErrorColor
    ToolStatusLook.Tint.CANCEL -> ToolCancelColor
    ToolStatusLook.Tint.CHECK -> ToolCheckColor
    ToolStatusLook.Tint.ACCENT -> accent
}

/**
 * A tool call in the chat (iOS ToolCapsuleView): a capsule with the tool's
 * glyph, its title and, once stopped, how long it took. While running it
 * shimmers, shows streaming dots and (with [onStop]) a stop square. Tap opens
 * the detail sheet; long-press opens a menu of the actions whose callback is set.
 *
 * @param allToolBlocks, onRetry, onOpenTerminalWithCommand kept for callers; the
 *   pill itself does not use them (Retry moved off the pill, the sheet opens via
 *   [onOpenDetail] and the ViewModel).
 * @param onStop cancels the whole stream: there is no per-tool cancel on either platform.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun ToolCallPill(
    block: AssistantBlock,
    @Suppress("UNUSED_PARAMETER") allToolBlocks: List<AssistantBlock> = listOf(block),
    @Suppress("UNUSED_PARAMETER") onRetry: (() -> Unit)? = null,
    onStop: (() -> Unit)? = null,
    @Suppress("UNUSED_PARAMETER") onOpenTerminalWithCommand: (String) -> Unit = {},
    onOpenDetail: (String) -> Unit = {},
    onRerunFromHere: (() -> Unit)? = null,
    onCopyDetails: (() -> Unit)? = null,
) {
    val pill = ToolPillModel.of(block, canStop = onStop != null, canRerun = onRerunFromHere != null, canCopyDetails = onCopyDetails != null)
    val glyphColor = toolStatusColor(pill.tint, toolAccentColor(block.toolName))
    val spoken = pill.stateLabel?.let { stringResource(it) }
    // The running sweep is the only motion: the tool glyph stays put so it
    // remains recognisable (the bottom status bar keeps the spinner). Reduced motion: no sweep.
    val sweep = if (pill.isLive && !com.usesenko.app.ui.theme.LocalReduceMotion.current) runningSweep() else null
    var menuOpen by remember { mutableStateOf(false) }

    // The capsule is as wide as its content up to the full row; the title gives
    // way (ellipsis) before the duration does.
    Row(Modifier.fillMaxWidth().padding(vertical = 3.dp)) {
        Box(Modifier.weight(1f, fill = false)) {
            Row(
                modifier = Modifier
                    .background(ChatColors.toolCapsuleBg, CircleShape)
                    // style: exception (Chat content: a tool call's pill in the reply)
                    .border(0.5.dp, ChatColors.toolBorder, CircleShape)
                    .clip(CircleShape)
                    .then(if (sweep != null) Modifier.sweepHighlight(sweep) else Modifier)
                    .combinedClickable(
                        onClick = { onOpenDetail(block.id) },
                        onLongClick = if (pill.longPressOpensMenu) ({ menuOpen = true }) else null,
                    )
                    .semantics { if (spoken != null) stateDescription = spoken }
                    .padding(horizontal = 12.dp)
                    .heightIn(min = 36.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Icon(
                    if (pill.usesErrorGlyph) Icons.Default.ErrorOutline else toolIconFor(block.toolName),
                    contentDescription = null,
                    tint = glyphColor,
                    modifier = Modifier.size(SenkoIconSize.inline),
                )
                Spacer(Modifier.width(8.dp))
                PillTitle(pill.title, pill.isLive)
                pill.duration?.let {
                    Spacer(Modifier.width(8.dp))
                    Label(
                        it,
                        11f,
                        MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.6f),
                        mono = true,
                        maxLines = 1,
                        softWrap = false,
                    )
                }
                if (pill.showsStop && onStop != null) {
                    Spacer(Modifier.width(8.dp))
                    StopSquare(onStop)
                }
            }
            val menuWidth = MessageMenus.widthDp(LocalConfiguration.current.screenWidthDp).dp
            SenkoMenu(
                expanded = menuOpen,
                onDismissRequest = { menuOpen = false },
                offset = DpOffset(0.dp, MessageMenus.OFFSET_Y_DP.dp),
                modifier = Modifier.widthIn(max = menuWidth),
                minWidth = menuWidth,
            ) {
                for (item in pill.menu) {
                    MessageMenuEntry(item) {
                        menuOpen = false
                        when (item) {
                            com.usesenko.app.ui.chat.messages.MessageMenuItem.RERUN_FROM_HERE -> onRerunFromHere?.invoke()
                            else -> onCopyDetails?.invoke()
                        }
                    }
                }
            }
        }
    }
}

/** Title, then the bouncing dots while the call runs (iOS). */
@Composable
private fun RowScope.PillTitle(title: String, live: Boolean) {
    Row(Modifier.weight(1f, fill = false), verticalAlignment = Alignment.CenterVertically) {
        Label(
            title,
            13f,
            MaterialTheme.colorScheme.onSurface,
            modifier = Modifier.weight(1f, fill = false),
            weight = FontWeight.Medium,
            maxLines = 1,
            ellipsis = true,
        )
        if (live) StreamingDotsText()
    }
}

/** Position of the shimmer band, -1 → 2 widths every 2.8 s. */
@Composable
private fun runningSweep(): State<Float> =
    rememberInfiniteTransition(label = "toolPillShimmer").animateFloat(
        initialValue = -1f,
        targetValue = 2f,
        // Linear so the band never pauses. Callers skip it under reduced motion.
        // style: exception (Motion: the tool pill's shimmer loops while the tool runs; 2.8 s is the loop's period)
        animationSpec = infiniteRepeatable(animation = tween(durationMillis = 2800, easing = LinearEasing)),
        label = "toolPillShimmerTranslate",
    )

/** A soft white band (60% of the width) drawn over the content at [sweep]. */
private fun Modifier.sweepHighlight(sweep: State<Float>): Modifier = drawWithContent {
    drawContent()
    val left = sweep.value * size.width
    // The sweep runs in reading order.
    inReadingDirection {
        drawRect(
            brush = Brush.linearGradient(
                // style: exception (Chat content: the running tool pill's sweep, white in both appearances)
                colors = listOf(Color.White.copy(alpha = 0f), Color.White.copy(alpha = 0.18f), Color.White.copy(alpha = 0f)),
                start = Offset(left, 0f),
                end = Offset(left + size.width * 0.6f, 0f),
            ),
        )
    }
}

/**
 * The pill's stop square (iOS ToolCapsuleView): a 10 dp square in an 18 dp
 * slot, with a 24 dp touch target overflowing the slot so the capsule keeps
 * its width.
 */
@Composable
private fun StopSquare(onStop: () -> Unit) {
    val label = stringResource(R.string.stop_tool)
    Box(Modifier.size(18.dp), contentAlignment = Alignment.Center) {
        Box(
            // style: exception (Chat content: a running tool pill's stop square)
            Modifier.requiredSize(24.dp).clip(RoundedCornerShape(6.dp)).clickable(onClickLabel = label, onClick = onStop),
            contentAlignment = Alignment.Center,
        ) {
            // style: exception (Chat content: a running tool pill's stop square)
            Box(Modifier.size(10.dp).clip(RoundedCornerShape(2.dp)).background(MaterialTheme.colorScheme.primary))
        }
    }
}

/**
 * The model's reasoning, collapsible (iOS ThinkingBlockView). A new block opens
 * while it streams (Appearance setting, read once) and closes when its stream
 * ends, unless the reader toggled it. Only the tail of a long text is laid out
 * inline, in a 300 dp scroller; past [ThinkingRules.HARD_CAP] the header opens a
 * native full-text viewer instead.
 *
 * @param isStreaming this block is still receiving text (the message's last block).
 * @param isLast this is the message's newest thinking block.
 */
@Composable
internal fun ThinkingBlock(block: AssistantBlock, isStreaming: Boolean, isLast: Boolean = true) {
    val context = LocalContext.current
    // Read once per block: a change to the setting reaches new blocks only.
    val autoExpand = remember(block.id) { autoExpandThinkingEnabled(context) }
    // Keyed by block id so a toggle on an earlier block survives while a later one streams.
    var expanded by remember(block.id) { mutableStateOf(ThinkingRules.opensExpanded(autoExpand, isLast, isStreaming)) }
    var userTouched by remember(block.id) { mutableStateOf(false) }
    LaunchedEffect(block.id, isStreaming) {
        if (ThinkingRules.closesWhenIdle(isStreaming, userTouched)) expanded = false
    }
    val tooLong = ThinkingRules.overHardCap(block.content.length)
    var viewerOpen by remember(block.id) { mutableStateOf(false) }
    ThinkingCard {
        // Only the header toggles: a drag in the scroller below must not count as a tap.
        ThinkingHeader(block, isStreaming, expanded, tooLong, MaterialTheme.colorScheme.primary) {
            userTouched = true
            if (tooLong) viewerOpen = true else expanded = !expanded
        }
        // Reduced motion: the body fades, the card does not grow or shrink.
        val reduceMotion = com.usesenko.app.ui.theme.LocalReduceMotion.current
        AnimatedVisibility(
            visible = expanded && !tooLong,
            enter = SenkoMotion.enter(reduceMotion, SenkoMotion.EMPHASIZED) { expandVertically(SenkoMotion.tween(SenkoMotion.EMPHASIZED)) },
            exit = SenkoMotion.exit(reduceMotion, SenkoMotion.EMPHASIZED) { shrinkVertically(SenkoMotion.tween(SenkoMotion.EMPHASIZED)) },
        ) {
            ThinkingBody(block, isStreaming)
        }
        if (tooLong && viewerOpen) ThinkingFullContentDialog(block.content) { viewerOpen = false }
    }
}

/** The block's tinted, outlined surface. */
@Composable
private fun ThinkingCard(content: @Composable ColumnScope.() -> Unit) {
    val tone = MaterialTheme.colorScheme.primary
    // style: exception (Chat content: the reply's thinking card)
    val shape = RoundedCornerShape(12.dp)
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(vertical = 4.dp)
            .background(tone.copy(alpha = 0.06f), shape)
            // style: exception (Chat content: the reply's thinking card)
            .border(0.5.dp, tone.copy(alpha = 0.15f), shape)
            .clip(shape)
            .padding(horizontal = 12.dp, vertical = 8.dp),
        content = content,
    )
}

@Composable
private fun ThinkingHeader(
    block: AssistantBlock,
    isStreaming: Boolean,
    expanded: Boolean,
    tooLong: Boolean,
    tone: Color,
    onTap: () -> Unit,
) {
    val chars = block.content.length
    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth().clickable(onClick = onTap)) {
        if (ThinkingRules.showsSpinner(isStreaming, block.toolStatus)) {
            // style: exception (Chat content: the thinking row's spinner, sized to its 13 sp line)
            CircularProgressIndicator(modifier = Modifier.size(13.dp), color = tone, strokeWidth = 1.5.dp)
        } else {
            Icon(painter = painterResource(R.drawable.senko_mark), contentDescription = null, tint = tone, modifier = Modifier.size(SenkoIconSize.inline))
        }
        Spacer(Modifier.width(6.dp))
        Label(stringResource(R.string.appearance_section_deep_thinking), 13f, tone, weight = FontWeight.SemiBold)
        Spacer(Modifier.weight(1f))
        if (chars > 0) {
            Label(ThinkingRules.countLabel(chars), 11f, tone.copy(alpha = 0.6f), weight = FontWeight.Medium, mono = true)
            Spacer(Modifier.width(4.dp))
        }
        if (tooLong) {
            Label(stringResource(R.string.thinking_view_full), 11f, tone, weight = FontWeight.Medium)
        } else {
            Icon(
                imageVector = if (expanded) Icons.Default.KeyboardArrowUp else Icons.Default.KeyboardArrowDown,
                contentDescription = stringResource(if (expanded) R.string.webpreview_collapse else R.string.office_draft_expand),
                tint = tone.copy(alpha = 0.5f),
                modifier = Modifier.size(SenkoIconSize.inline),
            )
        }
    }
}

/**
 * The open block's scroller. It follows the bottom while streaming until the
 * reader drags away from it, and resumes once they are back at the bottom.
 */
@Composable
private fun ThinkingBody(block: AssistantBlock, isStreaming: Boolean) {
    val scroll = rememberScrollState()
    val chars = block.content.length
    val tail = remember(block.id, chars) { ThinkingRules.window(block.content) }
    var awayFromBottom by remember(block.id) { mutableStateOf(false) }
    LaunchedEffect(scroll, block.id) {
        snapshotFlow { Triple(scroll.value, scroll.maxValue, scroll.isScrollInProgress) }.collect { (value, max, dragging) ->
            awayFromBottom = ThinkingRules.scrolledAway(awayFromBottom, value, max, dragging)
        }
    }
    val latest = rememberUpdatedState(block)
    LaunchedEffect(scroll, block.id, isStreaming) {
        if (!isStreaming) return@LaunchedEffect
        // scrollTo, not animateScrollTo: an animation is cancelled by the next tick.
        thinkingFollowTicks(latest) { scroll.maxValue }.collect {
            if (ThinkingRules.followsBottom(awayFromBottom, scroll.isScrollInProgress)) scroll.scrollTo(scroll.maxValue)
        }
    }
    Column(Modifier.padding(top = 6.dp).heightIn(max = ThinkingRules.MAX_HEIGHT_DP.dp).verticalScroll(scroll)) {
        if (tail.truncated) {
            val (shownK, totalK) = tail.hintArgs(chars)
            Label(
                stringResource(R.string.thinking_truncated_hint, shownK, totalK),
                11f,
                MaterialTheme.colorScheme.onSurface.copy(alpha = 0.35f),
                modifier = Modifier.padding(horizontal = 12.dp, vertical = 4.dp),
            )
        }
        Label(tail.text, 13f, MaterialTheme.colorScheme.onSurface.copy(alpha = 0.45f), lineHeight = 19f)
    }
}

/**
 * Full-screen viewer for reasoning over the inline cap: a native, selectable
 * TextView, which lays out very long text far faster than Compose Text.
 *
 * The viewer is a snapshot: the text set when it opens stays while the reply streams.
 */
@Composable
// style: exception (Chat content: a full-screen reader of the reply's reasoning text, selectable in a native view)
private fun ThinkingFullContentDialog(content: String, onDismiss: () -> Unit) {
    val ink = MaterialTheme.colorScheme.onSurface
    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(Modifier.fillMaxSize()) {
            Column(Modifier.fillMaxSize()) {
                ThinkingViewerHeader(onDismiss)
                AndroidView(
                    factory = { ctx ->
                        val body = TextView(ctx).apply {
                            textSize = 13f
                            setTextColor(ink.toArgb())
                            setTextIsSelectable(true)
                            setPadding(36, 24, 36, 48)
                            text = content
                        }
                        ScrollView(ctx).apply { addView(body) }
                    },
                    modifier = Modifier.fillMaxWidth().weight(1f),
                )
            }
        }
    }
}

@Composable
private fun ThinkingViewerHeader(onDismiss: () -> Unit) {
    Row(
        modifier = Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Label(
            stringResource(R.string.appearance_section_deep_thinking),
            15f,
            MaterialTheme.colorScheme.primary,
            weight = FontWeight.SemiBold,
        )
        Spacer(Modifier.weight(1f))
        SenkoActionButton(stringResource(android.R.string.ok), Icons.Outlined.Check, onDismiss, kind = SenkoActionKind.Secondary)
    }
}
